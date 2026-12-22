// Copyright (c) 2025 WSO2 LLC. (https://www.wso2.com).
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
import ballerina/http;
import ballerina/uuid;
import ballerinax/googleapis.calendar as gcalendar;

configurable string calendarId = ?;
configurable string disclaimerMessage = ?;

# Create an event in the calendar.
#
# + createCalendarEventRequest - Create calendar event request
# + creatorEmail - Event creator Email
# + meetUri - Meet URL
# + return - JSON response if successful, else an error
public isolated function createCalendarEvent(CreateCalendarEventRequest createCalendarEventRequest,
        string creatorEmail, string? meetUri) returns CreateCalendarEventResponse|error {

    // Internal participants validation.
    foreach string participant in createCalendarEventRequest.internalParticipants {
        if !isInternalEmail(participant.trim()) {
            return error(string `Invalid internal participant email: ${participant}`);
        }
    }

    // External participants validation.
    foreach string participant in createCalendarEventRequest.externalParticipants {
        if isInternalEmail(participant.trim()) {
            return error(string `Cannot add the internal participant, ${participant} as an external participant`);
        }
    }

    // Add hyperlink to the disclaimer message.
    string updatedDisclaimer = re `\$\{creatorEmail\}`
        .replace(disclaimerMessage, string `<a href="mailto:${creatorEmail}">${creatorEmail}</a>`);
    string separator = string `<hr style="border: none; border-top: 2px solid #ccc; margin: 15px 0;"><br>`;
    string updatedDescription = updatedDisclaimer + separator + createCalendarEventRequest.description;
    // Build recurrence rule array for Google Calendar.
    string[] recurrenceArray = [];
    boolean isRecurring = (createCalendarEventRequest?.isRecurring ?: false);
    if isRecurring {
        RecurrenceConfig? recurrenceSpec = createCalendarEventRequest?.recurrence;
        if recurrenceSpec is RecurrenceConfig {
            string rule = string `RRULE:FREQ=${recurrenceSpec.frequency.toUpperAscii()};UNTIL=${recurrenceSpec.untilUtc}`;
            recurrenceArray = [rule];
        }
    }

    // Format the event payload as required by the Google Calendar API.
    CreateCalendarEventPayload calendarEventPayload = {
        summary: createCalendarEventRequest.title,
        description: updatedDescription,
        'start: {
            dateTime: createCalendarEventRequest.startTime,
            timeZone: createCalendarEventRequest.timeZone
        },
        end: {
            dateTime: createCalendarEventRequest.endTime,
            timeZone: createCalendarEventRequest.timeZone
        },
        attendees: [
            {email: creatorEmail},
            ...createCalendarEventRequest.internalParticipants.map((email) => ({email: email.trim()})),
            ...createCalendarEventRequest.externalParticipants.map((email) => ({email: email.trim()}))
        ],
        guestsCanModify: true,
        recurrence: recurrenceArray,
        conferenceData: {
            createRequest: {
                requestId: uuid:createType4AsString(),
                conferenceSolutionKey: {
                    'type: CONFERENCE_SOLUTION_TYPE
                }
            }
        },
        meetUri: meetUri is string ? meetUri : null
    };

    http:Request req = new;
    json calendarEventPayloadJson = calendarEventPayload.toJson();
    req.setPayload(calendarEventPayloadJson);
    http:Response response = check calendarClient->post(string `/events/${creatorEmail}?sendUpdates=all`, req);

    if response.statusCode == 201 {
        json responseJson = check response.getJsonPayload();
        CreateCalendarEventResponse createCalendarEventResponse = check responseJson
        .cloneWithType(CreateCalendarEventResponse);
        return createCalendarEventResponse;
    }

    json? errorResponseBody = check response.getJsonPayload();
    return error(string `Status: ${response.statusCode}, Response: ${errorResponseBody.toJsonString()}`);
}

# Delete an event from the calendar.
#
# + eventId - Event Id
# + creatorEmail - Event creator Email
# + return - JSON response if successful, else an error
public isolated function deleteCalendarEvent(string eventId , string creatorEmail ) returns DeleteCalendarEventResponse|error {

    http:Response response = check calendarClient->delete(string `/events/${creatorEmail}/${eventId}`);

    if response.statusCode == 200 {
        json responseJson = check response.getJsonPayload();
        DeleteCalendarEventResponse deleteCalendarEventResponse = check responseJson
        .cloneWithType(DeleteCalendarEventResponse);
        return deleteCalendarEventResponse;
    }

    json? errorResponseBody = check response.getJsonPayload();
    return error(string `Status: ${response.statusCode}, Response: ${errorResponseBody.toJsonString()}`);
}

# Get an event from the calendar.
#
# + eventId - Event Id
# + creatorEmail - Event creator Email
# + return - JSON response if successful, else an error
public isolated function getCalendarEventAttachments(string eventId, string creatorEmail) returns gcalendar:Attachment[]|error? {

    http:Response response = check calendarClient->get(string `/calendars/${creatorEmail}/events/${eventId}`);

    if response.statusCode == 200 {
        json responseJson = check response.getJsonPayload();
        gcalendar:Event calendarEvent = check responseJson.cloneWithType(gcalendar:Event);
        if calendarEvent.attachments is () {
            return [];
        }
        return calendarEvent.attachments;
    }

    json? errorResponseBody = check response.getJsonPayload();
    return error(string `Status: ${response.statusCode}, Response: ${errorResponseBody.toJsonString()}`);
}

# Get a calendar event.
#
# + eventId - Event Id
# + creatorEmail - Event creator Email
# + return - The event if successful, else an error
public isolated function getCalendarEvent(string eventId, string creatorEmail) returns gcalendar:Event|error {

    http:Response response = check calendarClient->get(string `/calendars/${creatorEmail}/events/${eventId}`);

    if response.statusCode == 200 {
        json responseJson = check response.getJsonPayload();
        gcalendar:Event calendarEvent = check responseJson.cloneWithType(gcalendar:Event);
        return calendarEvent;
    }

    json? errorResponseBody = check response.getJsonPayload();
    return error(string `Status: ${response.statusCode}, Response: ${errorResponseBody.toJsonString()}`);
}

# Get all instances of a recurring event.
#
# + eventId - The master event Id
# + creatorEmail - Event creator Email
# + return - Array of event instances if successful, else an error
public isolated function getEventInstances(string eventId, string creatorEmail) returns gcalendar:Event[]|error {

    http:Response response = check calendarClient->get(
        string `/calendars/${creatorEmail}/events/${eventId}/instances`
    );

    if response.statusCode == 200 {
        json body = check response.getJsonPayload();
        if body is json[] {
            gcalendar:Event[] out = [];
            foreach json j in body {
                out.push(check j.cloneWithType(gcalendar:Event));
            }
            return out;
        }

        if body is map<json> {
            gcalendar:Event[] out = [];
            json? items = body["items"];
            if items is json[] {
                foreach json j in items {
                    out.push(check j.cloneWithType(gcalendar:Event));
                }
            }
            return out;
        }

        return error("Unexpected instances payload shape");
    }

    json? err = check response.getJsonPayload();
    return error(string `Status: ${response.statusCode}, Response: ${err.toJsonString()}`);
}

# Our own mail domains: staff moved from wso2.com to choreolabs.com, and both are in use
# until wso2.com is retired.
final string:RegExp internalEmailRegex = re `(?i:^([a-z0-9_\-\.]+)@(wso2|choreolabs)\.com$)`;

# Whether an email address is on one of our own domains (wso2.com or choreolabs.com).
#
# + email - The address to check
# + return - True when the address is ours, false for anyone else
public isolated function isInternalEmail(string email) returns boolean {
    return internalEmailRegex.isFullMatch(email);
}
