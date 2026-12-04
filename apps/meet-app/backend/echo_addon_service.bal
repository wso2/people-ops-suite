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
import meet_app.authorization;
import meet_app.calendar;
import meet_app.database;

import ballerina/http;
import ballerina/jwt;
import ballerina/lang.value;
import ballerina/log;

configurable int echoAddonListenerPort = 9095;

// OAuth2 client ids allowed to call this listener: the Asgardeo client-credentials app whose
// credentials the Echo add-on uses. Empty closes the listener (503), so it is off until
// configured.
configurable string[] & readonly echoAddonAllowedClients = [];

// Issuer and signing keys of the add-on's access token. The Choreo endpoint for this listener
// has gateway security OFF -- the gateway's OAuth2 would require the add-on's app to be
// subscribed to this API -- so the token is verified here instead. For Asgardeo:
// `https://api.asgardeo.io/t/<org>/oauth2/token` and `.../oauth2/jwks`. Either empty closes the
// listener (503).
configurable string echoAddonTokenIssuer = "";
configurable string echoAddonJwksUrl = "";

final readonly & jwt:ValidatorConfig echoAddonTokenValidator =
    authorization:serviceTokenValidator(echoAddonTokenIssuer, echoAddonJwksUrl);

// Link choices never matched to a saved event (the draft was discarded) are deleted after
// this many days.
const int STALE_PENDING_LINK_DAYS = 30;

# Request body of POST /meetings/pending, sent by the Echo add-on's Link click.
#
# Open, so fields the add-on sends for its own use (e.g. `opportunityName`) do not fail the
# binding.
#
# + meetingCode - Meet code of the link the draft already has, when the AM links again before
# saving; () to create a new armed space
# + meetingType - Call type the AM picked
# + opportunityId - Salesforce Opportunity Id, for a deal link
# + opportunityDetails - Compact JSON snapshot of the deal, as a JSON string
# + accountId - Salesforce Account Id
# + accountName - Account name, for display
# + leadId - Salesforce Lead Id, for an Inbound call
# + leadCompany - Lead's company, for display
# + description - Description the AM typed on the review card
# + linkedBy - Email of the AM who clicked Link
public type PendingLinkRequest record {
    string? meetingCode = ();
    string? meetingType = ();
    string? opportunityId = ();
    string? opportunityDetails = ();
    string? accountId = ();
    string? accountName = ();
    string? leadId = ();
    string? leadCompany = ();
    string? description = ();
    string? linkedBy = ();
};

# Response of POST /meetings/pending.
#
# + meetingUri - The link to set on the draft
# + meetingCode - Its Meet code, the key the choice is saved under
public type PendingLinkResponse record {|
    string meetingUri;
    string meetingCode;
|};

// Isolated listener, deliberately separate from the main Asgardeo-gated service on 9090: that
// one only admits USER tokens (email + groups), and the Echo add-on calls with a
// client-credentials token, verified here (signature, issuer, expiry, client id).
//
// Base path `/`: Choreo uses the service path as the endpoint's context, and on Stage only
// endpoints with context `/` have deployed (9091 and 9093, with non-root contexts, fail).
service / on new http:Listener(echoAddonListenerPort) {

    # The Echo add-on's Link click on a draft event. Creates the armed Meet space (or keeps the
    # draft's existing one) and saves the AM's deal, account or lead choice under its Meet
    # code. The calendar watch copies the choice onto the meeting when the event is saved, so
    # the AM does not have to reopen the event.
    #
    # + authHeader - `Authorization: Bearer <access token>` from the add-on
    # + request - The AM's choice
    # + return - The link and its Meet code; 400 for a malformed meeting code or no deal,
    # account or lead; 401 for a caller
    # that is not allowed; 503 while no caller is configured; 500 if the space or the save fails
    resource function post meetings/pending(
            @http:Header {name: "Authorization"} string? authHeader,
            @http:Payload PendingLinkRequest request)
            returns PendingLinkResponse|http:BadRequest|http:Unauthorized|http:ServiceUnavailable|
                http:InternalServerError {

        if echoAddonAllowedClients.length() == 0 || echoAddonTokenIssuer.trim() == ""
                || echoAddonJwksUrl.trim() == "" {
            log:printError("POST /meetings/pending refused: echoAddonAllowedClients, echoAddonTokenIssuer "
                    + "and echoAddonJwksUrl must all be configured.");
            return <http:ServiceUnavailable>{body: {message: "Not configured."}};
        }
        string|error caller = authorization:authorizeServiceCaller(authHeader, echoAddonTokenValidator,
                echoAddonAllowedClients);
        if caller is error {
            log:printError("Refused an Echo add-on call.", caller);
            return <http:Unauthorized>{body: {message: "Unauthorized."}};
        }
        // Checked before a space is created, so a bad request leaves no orphan space and never
        // overwrites a saved choice with an empty one.
        if !hasLinkTarget(request) {
            return <http:BadRequest>{body: {message: "One of opportunityId, accountId or leadId is required."}};
        }

        string meetingUri;
        string meetingCode;
        string? requestedCode = blankToNil(request.meetingCode);
        if requestedCode is string {
            // Linking again before the save: keep the draft's link, replace the choice.
            string code = requestedCode.toLowerAscii();
            if !isMeetingCode(code) {
                return <http:BadRequest>{body: {message: "meetingCode is not a Meet code."}};
            }
            meetingCode = code;
            meetingUri = string `https://meet.google.com/${code}`;
        } else {
            string|error created = calendar:createArmedMeet();
            if created is error {
                log:printError("Could not create an armed Meet space for the Echo add-on.", created);
                return <http:InternalServerError>{body: {message: "Could not create the meeting link."}};
            }
            string? code = meetingCodeFromUri(created);
            if code is () {
                log:printError(string `CES returned a meeting URI with no Meet code: ${created}`);
                return <http:InternalServerError>{body: {message: "Could not create the meeting link."}};
            }
            meetingCode = code;
            meetingUri = created;
        }

        error? saved = database:upsertPendingMeetingLink(toPendingMeetingLink(request, meetingCode));
        if saved is error {
            log:printError(string `Could not save the pending link for ${meetingCode}.`, saved);
            return <http:InternalServerError>{body: {message: "Could not save the link."}};
        }
        log:printInfo("Saved a pending link from the Echo add-on.", meetingCode = meetingCode,
                caller = caller, reused = requestedCode is string);

        // Best effort: a failure here only delays the cleanup to the next link.
        int|error removed = database:deleteStalePendingMeetingLinks(STALE_PENDING_LINK_DAYS);
        if removed is error {
            log:printError("Could not delete stale pending links.", removed);
        } else if removed > 0 {
            log:printInfo("Deleted stale pending links.", count = removed);
        }

        return {meetingUri, meetingCode};
    }
}

# Whether the request links a deal, account or lead. A call-type-only choice needs no pending
# row: the event's own properties carry it once saved.
#
# + request - The add-on's request
# + return - True if any of opportunityId, accountId or leadId is non-blank
isolated function hasLinkTarget(PendingLinkRequest request) returns boolean =>
    blankToNil(request.opportunityId) is string || blankToNil(request.accountId) is string ||
        blankToNil(request.leadId) is string;

# Whether a string is a Meet code (`abc-defg-hij`, lowercase).
#
# + code - The candidate
# + return - True for a Meet code
isolated function isMeetingCode(string code) returns boolean =>
    re `[a-z]{3}-[a-z]{4}-[a-z]{3}`.isFullMatch(code);

# The Meet code in a `https://meet.google.com/xxx-xxxx-xxx` URI, lowercase.
#
# + uri - The meeting URI
# + return - The code, or () if the URI has none
isolated function meetingCodeFromUri(string uri) returns string? {
    string[] parts = re `/`.split(uri);
    string last = parts[parts.length() - 1];
    // Drop a query string, e.g. `?hs=122`.
    string code = re `\?`.split(last)[0].trim().toLowerAscii();
    return isMeetingCode(code) ? code : ();
}

# Maps the add-on's request onto the row saved under the Meet code. Blank values are stored
# as NULL, and a deal snapshot that is not valid JSON is dropped (the JSON column would reject
# it) rather than failing the link.
#
# + request - The add-on's request
# + meetingCode - The Meet code to save it under
# + return - The row to save
isolated function toPendingMeetingLink(PendingLinkRequest request, string meetingCode)
        returns database:PendingMeetingLink {
    string? details = blankToNil(request.opportunityDetails);
    if details is string && value:fromJsonString(details) is error {
        log:printWarn(string `Dropped an opportunityDetails snapshot that is not valid JSON for ${meetingCode}.`);
        details = ();
    }
    return {
        meetingCode,
        meetingType: blankToNil(request.meetingType),
        opportunityId: blankToNil(request.opportunityId),
        opportunityDetails: details,
        accountId: blankToNil(request.accountId),
        accountName: blankToNil(request.accountName),
        leadId: blankToNil(request.leadId),
        leadCompany: blankToNil(request.leadCompany),
        description: blankToNil(request.description),
        linkedBy: blankToNil(request.linkedBy)
    };
}

# A trimmed string, or () when blank.
#
# + s - The value
# + return - The trimmed value, or () if it is () or blank
isolated function blankToNil(string? s) returns string? {
    if s is () {
        return;
    }
    string trimmed = s.trim();
    return trimmed == "" ? () : trimmed;
}
