// Copyright (c) 2026 WSO2 LLC. (https://www.wso2.com).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License.
import meet_app.calendar;
import meet_app.database;

import ballerina/http;
import ballerina/log;

configurable int calendarWatchListenerPort = 9093;
configurable string sharedAccountEmail = ?;
configurable string calendarWatchToken = ?;

function init() returns error? {
 
    if calendarWatchToken.trim() == "" {
        return error("calendarWatchToken is not configured; refusing to start with an empty " +
                "watch-channel secret (the /calendar-watch and /register endpoints would fail open).");
    }
}

service /calendar\-watch on new http:Listener(calendarWatchListenerPort) {

    # One-time manual setup/testing endpoint: registers a watch channel on the Shared
    # Account's calendar directly. Routine renewal is handled by the separate
    # meet-watch-renewal Choreo Scheduled Task. 
    # + webhookUrl - Publicly reachable URL for Google to send pings to
    # + channelId - Unique ID for this channel (pick any new string each time you register)
    # + adminToken - Must match the configured calendarWatchToken. Sent as a header rather
    # than a query parameter so the Choreo gateway doesn't write the shared secret into its
    # request logs 
    # + return - The registered channel's details, or error
    resource function post register(string webhookUrl, string channelId,
            @http:Header {name: "X-Admin-Token"} string adminToken)
            returns calendar:WatchChannelResponse|http:InternalServerError|http:Unauthorized {
        if adminToken != calendarWatchToken {
            log:printError("Calendar watch registration attempt had a missing or mismatched admin token; refusing.");
            return <http:Unauthorized>{body: {message: "Unauthorized."}};
        }

        calendar:WatchChannelResponse|error result = calendar:watchCalendar(webhookUrl, channelId, calendarWatchToken);
        if result is error {
            log:printError("Failed to register calendar watch channel.", result);
            return <http:InternalServerError>{body: {message: "Failed to register calendar watch."}};
        }
        return result;
    }

    # Receives Google's push notification pings - these carry no event data, just headers
    # telling you something changed and which channel it was.
    #
    # + xGoogChannelToken - Shared secret, must match calendarWatchToken
    # + xGoogResourceState - "sync" on the initial confirmation ping, "exists" on real changes
    # + return - 200 once processed; 503 on a genuine processing failure, since Google's docs
    #   confirm 500/502/503/504 responses are retried with backoff.
    resource function post .(@http:Header {name: "X-Goog-Channel-Token"} string? xGoogChannelToken,
            @http:Header {name: "X-Goog-Resource-State"} string? xGoogResourceState)
            returns http:Ok|http:ServiceUnavailable {
        if xGoogChannelToken != calendarWatchToken {
            log:printError("Calendar watch ping had a mismatched or missing channel token; ignoring.");
            return <http:Ok>{body: {message: "ignored"}};
        }

        // The very first ping after registering a channel is just a confirmation, not a
        // real change -- nothing to sync yet.
        if xGoogResourceState == "sync" {
            return <http:Ok>{body: {message: "sync acknowledged"}};
        }

        error? result = processCalendarChanges();
        if result is error {
            log:printError("Failed to process calendar changes.", result);
            return <http:ServiceUnavailable>{body: {message: "Failed to process calendar changes; retry."}};
        }
        return <http:Ok>{body: {message: "ok"}};
    }
}

// Consecutive-failure count per event ID, so one permanently-broken event can't block the
// sync token forever -- it gets a bounded number of retries, then is given up on (loudly),
// rather than either silently dropping it on the first failure or stalling everything else
isolated map<int> eventFailureCounts = {};
const int MAX_CONSECUTIVE_EVENT_FAILURES = 3;

// Google can deliver multiple push pings back-to-back with no guarantee of serialized
// delivery -- without this guard, concurrent runs could read the same syncToken and race
// to write nextSyncToken. upsertMeetRecording is idempotent, so this couldn't lose data,
// only cause redundant reprocessing; guarding it is simpler than relying on that.
isolated boolean calendarChangesProcessingInProgress = false;

isolated function processCalendarChanges() returns error? {
    lock {
        if calendarChangesProcessingInProgress {
            return;
        }
        calendarChangesProcessingInProgress = true;
    }
    error? result = fetchProcessAndStoreCalendarChanges();
    lock {
        calendarChangesProcessingInProgress = false;
    }
    return result;
}

isolated function fetchProcessAndStoreCalendarChanges() returns error? {
    string? syncToken = check database:getSyncToken();
    calendar:ChangedEventsResult changes = check calendar:getChangedEvents(syncToken);

    boolean readyToAdvance = true;
    foreach json event in changes.events {
        string eventId = check event.id.ensureType(string);
        error? result = registerEventIfRelevant(event);
        if result is error {
            int attempts = bumpFailureCount(eventId);
            if attempts >= MAX_CONSECUTIVE_EVENT_FAILURES {
                log:printError(string `Giving up on event ${eventId} after ${attempts} failed attempts; ` +
                        "it will not be retried again.", result);
                clearFailureCount(eventId);
            } else {
                log:printError(string `Event ${eventId} failed (attempt ${attempts}/${MAX_CONSECUTIVE_EVENT_FAILURES}); ` +
                        "will retry next poll.", result);
                readyToAdvance = false;
            }
        } else {
            clearFailureCount(eventId);
        }
    }

    if readyToAdvance {
        check database:setSyncToken(changes.nextSyncToken);
    }
}

isolated function bumpFailureCount(string eventId) returns int {
    lock {
        int next = (eventFailureCounts[eventId] ?: 0) + 1;
        eventFailureCounts[eventId] = next;
        return next;
    }
}

isolated function clearFailureCount(string eventId) {
    lock {
        _ = eventFailureCounts.removeIfHasKey(eventId);
    }
}

isolated function registerEventIfRelevant(json event) returns error? {
    json|error conferenceData = event.conferenceData;
    if conferenceData is error {
        // No conference on this event at all 
        return;
    }

    json|error conferenceType = conferenceData.conferenceSolution.'key.'type;
    if conferenceType is error || conferenceType != "addOn" {
        return;
    }

    string eventId = check event.id.ensureType(string);
    string title = check event.summary.ensureType(string);
    string organizerEmail = check event.organizer.email.ensureType(string);
    string startTime = check event.'start.dateTime.ensureType(string);
    string endTime = check event.end.dateTime.ensureType(string);
    // entryPoints can hold more than just the video link (e.g. a phone dial-in entry
    // alongside it) -- entryPoints[0] isn't guaranteed to be the video one, so find it by
    // type explicitly rather than assuming position.
    json[] entryPoints = check conferenceData.entryPoints.ensureType();
    string? meetingUri = ();
    foreach json entryPoint in entryPoints {
        string|error entryPointType = entryPoint.entryPointType.ensureType(string);
        if entryPointType is string && entryPointType == "video" {
            meetingUri = check entryPoint.uri.ensureType(string);
            break;
        }
    }
    if meetingUri is () {
        // No video entry point -- nothing to record against, skip this event.
        return;
    }
    string[] uriParts = re `/`.split(meetingUri);
    string meetingCode = uriParts[uriParts.length() - 1];

    string spaceName = check calendar:resolveSpaceName(meetingCode);

    // Written by the Echo add-on onto every event it creates or links, as PRIVATE extended
    // properties -- which Google scopes to the one calendar copy they were set on (the
    // organizer's), not to the event generally. The Shared Account's own copy of this event
    //  never has them, so they're
    // read from a separate, targeted fetch of the organizer's own copy instead, impersonated
    // via CES's existing DWD credential. A failure here (or the properties genuinely being
    // absent, e.g. an event tagged addOn by mistake with no deal linked) is not fatal --
    // the meeting is still tracked, just without opportunity data.
    string? opportunityId = ();
    string? opportunityDetails = ();
    string? meetingType = ();
    string? accountId = ();
    string? accountName = ();
    string? leadId = ();
    string? leadCompany = ();
    json|error organizerEventResult = calendar:getEvent(organizerEmail, eventId);
    if organizerEventResult is error {
        log:printError(string `Could not fetch organizer's own copy of event ${eventId} to read ` +
                "opportunity properties; continuing without them.", organizerEventResult);
    } else {
        json|error opportunityIdResult = organizerEventResult.extendedProperties.'private.revos_opportunity_id;
        if opportunityIdResult is string && opportunityIdResult.trim() != "" {
            opportunityId = opportunityIdResult;
        }

        // Compact deal snapshot (name, stage, amount, account, close date) the add-on writes
        // as one JSON-string property. 
        if opportunityId is string {
            json|error opportunitySnapshotResult =
                organizerEventResult.extendedProperties.'private.revos_opportunity_snapshot;
            if opportunitySnapshotResult is string {
                opportunityDetails = opportunitySnapshotResult;
            }
        }

        // The call type the user picked in the add-on (`monthly_weekly`, `renewal`,
        // `internal`, ...)
        json|error callTypeResult = organizerEventResult.extendedProperties.'private.revos_call_type;
        if callTypeResult is string && callTypeResult.trim() != "" {
            meetingType = callTypeResult;
        }

        // The account link, written for call types that target an account rather than a
        // deal 
        json|error accountIdResult = organizerEventResult.extendedProperties.'private.revos_account_id;
        if accountIdResult is string && accountIdResult.trim() != "" {
            accountId = accountIdResult;
            json|error accountNameResult =
                organizerEventResult.extendedProperties.'private.revos_account_name;
            if accountNameResult is string && accountNameResult.trim() != "" {
                accountName = accountNameResult;
            }
        }

        [leadId, leadCompany] = readLeadLink(organizerEventResult);
    }

    // The Echo add-on's Link click saves the AM's choice under the Meet code before the
    // event is saved (POST /meetings/pending on the Echo add-on listener), because an add-on cannot write the
    // private properties above until after the save -- which used to need the AM to reopen
    // the event. A read failure is returned so the event is retried rather than registered
    // without its deal.
    database:PendingMeetingLink? pending = check database:getPendingMeetingLink(meetingCode.toLowerAscii());
    LinkFields link = mergeLinkFields({
        opportunityId,
        opportunityDetails,
        meetingType,
        accountId,
        accountName,
        leadId,
        leadCompany
    }, pending);

    json[] attendees = [];
    json|error attendeesResult = event.attendees;
    if attendeesResult is json[] {
        attendees = attendeesResult;
    }

    string:RegExp wso2EmailRegex = re `(?i:^([a-z0-9_\-\.]+)@wso2\.com$)`;
    string[] internalEmails = [];
    string[] externalEmails = [];
    foreach json attendee in attendees {
        string attendeeEmail = check attendee.email.ensureType(string);
        if attendeeEmail == organizerEmail || attendeeEmail == sharedAccountEmail {
            continue;
        }
        if wso2EmailRegex.isFullMatch(attendeeEmail) {
            internalEmails.push(attendeeEmail);
        } else {
            externalEmails.push(attendeeEmail);
        }
    }

    _ = check database:registerMeetRecording({
        spaceName,
        title,
        googleEventId: eventId,
        organizer: organizerEmail,
        startTime,
        endTime,
        internalParticipants: string:'join(", ", ...internalEmails),
        externalParticipants: string:'join(", ", ...externalEmails),
        recordingState: database:PENDING,
        driveFileId: (),
        opportunityId: link.opportunityId,
        opportunityDetails: link.opportunityDetails,
        meetingType: link.meetingType,
        accountId: link.accountId,
        accountName: link.accountName,
        leadId: link.leadId,
        leadCompany: link.leadCompany
    }, SYSTEM_ACTOR);

    // The choice is on the meeting now. Later notifications for this event find no pending
    // row and pass empty link values, which the registration keeps the stored ones for. A
    // failed delete is only logged: the row is matched to nothing else and the stale-link
    // cleanup removes it. Only the version read above is deleted, so a choice rewritten in
    // between is kept for the next notification.
    if pending is database:PendingMeetingLink {
        error? deleted = database:deletePendingMeetingLink(pending);
        if deleted is error {
            log:printError(string `Could not delete the pending link for ${pending.meetingCode}.`, deleted);
        }
    }

    // A rep can link the deal, account or lead after the call, once every artifact is already
    // attached. No artifact notification will arrive again to trigger the logging, so check
    // here too. Normally a single read: it returns early unless the meeting is complete, not
    // yet logged and has a target, and its claim stops a call being logged twice.
    logCallActivityIfComplete(spaceName);
}

# The Salesforce link and call type a meeting is registered with.
#
# + opportunityId - Salesforce Opportunity Id
# + opportunityDetails - Compact JSON snapshot of the deal
# + meetingType - Call type the AM picked
# + accountId - Salesforce Account Id
# + accountName - Account name
# + leadId - Salesforce Lead Id
# + leadCompany - Lead's company
type LinkFields record {|
    string? opportunityId = ();
    string? opportunityDetails = ();
    string? meetingType = ();
    string? accountId = ();
    string? accountName = ();
    string? leadId = ();
    string? leadCompany = ();
|};

# Picks the link a meeting is registered with. The event's own private properties win: they
# are written after the save, so they are the AM's latest choice (e.g. a different deal picked
# on a reopen). The link saved at the Link click is used only when the event has no deal,
# account or lead of its own; the event's call type, if it has one, still wins.
#
# + fromEvent - The link read from the organizer's copy of the event
# + pending - The link saved at the add-on's Link click, if any
# + return - The link to register
isolated function mergeLinkFields(LinkFields fromEvent, database:PendingMeetingLink? pending) returns LinkFields {
    boolean eventLinked = fromEvent.opportunityId is string || fromEvent.accountId is string
        || fromEvent.leadId is string;
    if pending is () || eventLinked {
        return fromEvent;
    }
    return {
        opportunityId: pending.opportunityId,
        opportunityDetails: pending.opportunityId is string ? pending.opportunityDetails : (),
        meetingType: fromEvent.meetingType ?: pending.meetingType,
        accountId: pending.accountId,
        accountName: pending.accountId is string ? pending.accountName : (),
        leadId: pending.leadId,
        leadCompany: pending.leadId is string ? pending.leadCompany : ()
    };
}

# Reads the lead link the add-on writes for the call type that targets a Salesforce Lead
# (Inbound): `revos_lead_id`, plus `revos_lead_company` for display. Blank values count as
# absent.
#
# + organizerEvent - The organizer's own copy of the event, where the private properties live
# + return - [lead id, lead company]; each () when absent
isolated function readLeadLink(json organizerEvent) returns [string?, string?] {
    json|error leadIdResult = organizerEvent.extendedProperties.'private.revos_lead_id;
    if leadIdResult !is string || leadIdResult.trim() == "" {
        return [(), ()];
    }
    json|error leadCompanyResult = organizerEvent.extendedProperties.'private.revos_lead_company;
    string? leadCompany = leadCompanyResult is string && leadCompanyResult.trim() != "" ? leadCompanyResult : ();
    return [leadIdResult, leadCompany];
}
