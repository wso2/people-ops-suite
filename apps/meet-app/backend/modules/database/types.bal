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
import ballerina/sql;
import ballerinax/mysql;

# [Configurable] Database configs.
type DatabaseConfig record {|
    # If the MySQL server is secured, the username
    string user;
    # The password of the MySQL server for the provided username
    string password;
    # The name of the database
    string database;
    # Hostname of the MySQL server
    string host;
    # Port number of the MySQL server
    int port;
    # The `mysql:Options` configurations
    mysql:Options options?;
    # The `sql:ConnectionPool` configurations
    sql:ConnectionPool connectionPool?;
|};

# [Database] Insert type for Meeting.
public type AddMeetingPayload record {|
    # Title of the meeting
    string title;
    # Google event ID
    string googleEventId;
    # Host of the meeting
    string host;
    # Creator of the event
    string eventCreator;
    # Internal participants' email list
    string internalParticipants;
    # Meeting start time in ISO format
    string startTime;
    # Meeting end time in ISO format
    string endTime;
    # Whether the meeting is recurring
    boolean isRecurring;
    # Recurrence rule of the meeting
    string? recurrence_rule;
    # Meeting type
    string meetingType;
    # Business unit  of the host
    string? businessUnit;
    # Team of the host
    string? team;
    # Sub team of the host 
    string? subTeam;
    # Unit  of the host
    string? unit;
|};

# [Database]Meeting type.
public type Meeting record {|
    # Auto-increment meeting ID
    int meetingId;
    # Title of the meeting
    string title;
    # Google event ID
    string googleEventId;
    # Host of the meeting
    string host;
    # Meet creator email
    string eventCreator;
    # Meeting start time
    string startTime;
    # Meeting end time
    string endTime;
    # Internal participants' email list
    string internalParticipants;
    # External (not wso2.com or choreolabs.com) attendees, comma-joined.
    string? externalParticipants;
    # Meeting status (e.g., 'ACTIVE', 'CANCELLED')
    MeetingStatus meetingStatus;
    # Timestamp when created
    string createdOn;
    # Person who created the meeting
    string createdBy;
    # Timestamp when updated
    string updatedOn;
    # Person who updated the meeting
    string updatedBy;
    # Total Count of Meeting
    int totalCount;
    # Time Status (e.g., 'PAST', 'UPCOMING')
    TimeStatus timeStatus;
    # Whether the meeting is recurring
    boolean isRecurring;
    # Recurrence rule of the meeting
    string? recurrence_rule;
    # Call type / meeting category. Written by the calendar add-on's linking flow
    string? meetingType;
    # Salesforce Opportunity the meeting was linked to, Null for account- and lead-targeted calls.
    string? opportunityId;
    # Compact deal snapshot as a JSON string 
    string? opportunityDetails;
    # Salesforce Account the meeting was linked to. Set for account-targeted calls,
    # where no opportunity exists to carry the customer.
    string? accountId;
    # The account's display name, denormalised so the list needs no Salesforce call.
    string? accountName;
    # Salesforce Lead the meeting was linked to. Set for lead-targeted (Inbound) calls.
    string? leadId = ();
    # The lead's company, denormalised like accountName.
    string? leadCompany = ();
    # Drive file id of the recording, once the pipeline has attached one. Optional for the
    # same reason as the fields above
    string? driveFileId;
    # Google Doc ids for the transcript and the smart notes, plus Meet's own resource name
    # for the transcript.
    string? transcriptFileId;
    string? transcriptName;
    string? smartNotesFileId;
|};

# [Database]RawMeetingTypes type.
public type RawMeetingTypes record {|
    # Meeting Domain
    string domain;
    # Meeting Types
    string types;
|};

# [Database]MeetingTypes type.
public type MeetingTypes record {|
    # Meeting Domain
    string domain;
    # Meeting Types
    string[] types;
|};

# [Database]MeetingStatus enum.
public enum MeetingStatus {
    ACTIVE = "ACTIVE",
    CANCELLED = "CANCELLED"
};

# [Database]TimeStatus enum.
public enum TimeStatus {
    PAST = "PAST",
    UPCOMING = "UPCOMING"
};

# [Database]Meeting type counts.
public type MeetingTypeStat record {|
    # Type of the meeting
    string meeting_type;
    # Number of meetings
    int count;
|};

# [Database]Meeting counts per host.
public type MeetingHostStat record {|
    # Email address of host 
    string host;
    # Total number of active meetings
    int count;
    # Team of the host
    string? team;
    # Sub team of the host
    string? subTeam;
|};

# [Database]Scheduled meeting count for a month.
#
# + month_key - The month
# + count - Number of meetings scheduled
public type ScheduledMeetingStat record {|
    string month_key;
    int count;
|};

# [Database] Recording processing state, for auto-recorded meetings tracked via the add-on.
public enum RecordingState {
    PENDING,
    ATTACHED,
    FAILED
}

# [Database] Insert/update payload for an auto-recorded meeting row.
#
# + title - The event's title
# + spaceName - Resource name of the Meet space (e.g. `spaces/abc123`) -- the lookup key
# + googleEventId - Calendar event ID the space was created for
# + organizer - Email of the event organizer
# + startTime - Event start time
# + endTime - Event end time
# + internalParticipants - wso2.com and choreolabs.com attendees, comma-joined
# + externalParticipants - Attendees on any other domain, comma-joined
# + recordingState - Current processing state
# + driveFileId - Drive file ID of the recording, once resolved
# + opportunityId - Salesforce Opportunity ID this call was scheduled for, if any
# + opportunityDetails - Compact JSON snapshot of the deal (name, stage, amount, account, close
# date), as a raw JSON string -- stored as-is, not parsed, since nothing here needs individual
# fields out of it
public type MeetRecordingPayload record {|
    string title;
    string spaceName;
    string googleEventId;
    string organizer;
    string startTime;
    string endTime;
    string internalParticipants;
    string externalParticipants;
    RecordingState recordingState;
    string? driveFileId = ();
    string? opportunityId = ();
    string? opportunityDetails = ();
    # Call type the add-on's linking flow recorded. Lands in `meeting_type`.
    string? meetingType = ();
    # Salesforce Account link, for call types that target an account rather than a deal.
    string? accountId = ();
    string? accountName = ();
    # Salesforce Lead link, for the call type that targets a lead (Inbound).
    string? leadId = ();
    string? leadCompany = ();
|};

# [Database] An auto-recorded meeting row, read back by space name.
#
# + meetingId - Auto-increment meeting ID
# + spaceName - Resource name of the Meet space
# + title - The event's title
# + googleEventId - Calendar event ID
# + organizer - Email of the event organizer
# + startTime - Event start time
# + endTime - Event end time
# + internalParticipants - wso2.com and choreolabs.com attendees, comma-joined
# + externalParticipants - Attendees on any other domain, comma-joined
# + recordingState - Current processing state
# + driveFileId - Drive file ID of the recording, if resolved yet
# + opportunityId - Salesforce Opportunity ID this call was scheduled for, if any
# + opportunityDetails - Compact JSON snapshot of the deal, as a raw JSON string
# + transcriptState - Current transcript processing state, () if no transcript for this
# meeting (either transcription wasn't enabled, or no transcript-ready notification has
# arrived yet) -- reuses RecordingState rather than a separate enum with the same member
# names, which would collide as duplicate module-level constants
# + transcriptFileId - Drive file ID (Google Doc) of the transcript, if resolved yet
# + smartNotesState - Current smart-notes processing state, () if no smart notes for this
# meeting; same reused-RecordingState and NULL-means-"none" semantics as transcriptState
# + smartNotesFileId - Drive file ID (Google Doc, separate from the transcript's) of the
# smart notes, if resolved yet
# + callActivityId - Salesforce activity Id logged against this meeting's opportunity once
# the recording, transcript and smart notes have all reached ATTACHED. `()` means it hasn't
# been logged yet, CALL_ACTIVITY_CLAIMED means a run currently holds the one-shot claim, and
# anything else is the real activity Id
public type MeetRecordingRow record {|
    int meetingId;
    string spaceName;
    string title;
    string googleEventId;
    string organizer;
    string startTime;
    string endTime;
    string internalParticipants;
    string externalParticipants;
    RecordingState recordingState;
    string? driveFileId;
    string? opportunityId;
    string? opportunityDetails;
    # Salesforce Account the meeting was linked to.
    string? accountId;
    RecordingState? transcriptState;
    string? transcriptFileId;
    # Meet's own resource name for the transcript. What the timed-entries API needs; NULL
    # on rows written before it was stored, which fall back to the Drive document.
    string? transcriptName;
    RecordingState? smartNotesState;
    string? smartNotesFileId;
    string? callActivityId;
    # Call type the add-on wrote on the event (`revos_call_type`), e.g. `internal`.
    string? meetingType = ();
    # Salesforce Lead the meeting was linked to (Inbound calls).
    string? leadId = ();
|};

# Sentinel written into `call_activity_id` to claim the one-shot Salesforce call-activity
# logging before the remote call is made. Distinguishes "a run is working on this right
# now" from "not logged yet" (NULL) and from a real activity Id, so a redelivered Pub/Sub
# notification can't produce a second activity for the same meeting. Deliberately not a
# valid Salesforce Id shape, so it can never be mistaken for one.
public const string CALL_ACTIVITY_CLAIMED = "IN_PROGRESS";

# [Database] Which kind of call output a part is. Each kind has its own table
# (`meeting_recording`, `meeting_transcript`, `meeting_smart_note`) of the same shape.
public enum PartKind {
    RECORDING_PART = "recording",
    TRANSCRIPT_PART = "transcript",
    SMART_NOTE_PART = "smart note"
}

# Prefix of the placeholder name the V6 migration gave each meeting's existing file, which was
# stored without its Meet resource name. Never the start of a real Meet name.
public const string LEGACY_PART_PREFIX = "legacy:";

# [Database] One part of a call: a recording, transcript or smart notes session. A call can
# produce several of each -- every stop and restart is a new part.
#
# + id - Row id, which the API uses to address the part
# + meetingId - Meeting the part belongs to
# + name - Meet's resource name (e.g. `conferenceRecords/abc/recordings/xyz`), or a
# LEGACY_PART_PREFIX placeholder on a part copied in by the V6 migration
# + conferenceRecord - The call, e.g. `conferenceRecords/abc`; () on copied-in parts
# + driveFileId - Drive file id
# + startTime - When the part started, `yyyy-MM-dd HH:mm:ss` UTC; () when unknown
# + endTime - When the part ended, same format; () when unknown
# + state - Processing state
public type MeetingPart record {|
    int id;
    int meetingId;
    string name;
    string? conferenceRecord;
    string? driveFileId;
    string? startTime;
    string? endTime;
    RecordingState state;
|};

# [Database] Insert/update payload for one part, keyed by its Meet resource name.
#
# + meetingId - Meeting the part belongs to
# + name - Meet's resource name
# + conferenceRecord - The call, if known
# + driveFileId - Drive file id
# + startTime - When the part started, RFC 3339 as Meet gives it; () or "" when unknown
# + endTime - When the part ended, RFC 3339; () or "" when unknown
# + state - Processing state
public type MeetingPartPayload record {|
    int meetingId;
    string name;
    string? conferenceRecord = ();
    string driveFileId;
    string? startTime = ();
    string? endTime = ();
    RecordingState state;
|};

# [Database] An add-on meeting recent enough for the parts backfill.
#
# + meetingId - Auto-increment meeting ID
# + spaceName - Resource name of the Meet space
# + title - The event's title
# + googleEventId - Calendar event ID, whose attachments list every part the pipeline attached
# + organizer - Email of the event organizer, whose copy of the event the parts were attached to
# + startTime - Scheduled start, `yyyy-MM-dd HH:mm:ss` UTC
# + endTime - Scheduled end, same format
public type PartsBackfillCandidate record {|
    int meetingId;
    string spaceName;
    string title;
    string googleEventId;
    string organizer;
    string startTime;
    string endTime;
|};

# [Database] An Inbound meeting whose lead link is not stored yet: a candidate for the
# lead backfill.
#
# + meetingId - Auto-increment meeting ID
# + spaceName - Resource name of the Meet space
# + title - The event's title
# + googleEventId - Calendar event ID
# + organizer - Email of the event organizer, whose copy of the event holds the link
# + startTime - Event start time
public type LeadBackfillCandidate record {|
    int meetingId;
    string spaceName;
    string title;
    string googleEventId;
    string organizer;
    string startTime;
|};

# [Database] The AM's link choice, saved by the Echo add-on's Link click before the event is
# saved, keyed by the Meet code. The calendar watch copies it onto the `meeting` row.
#
# + meetingCode - Meet code from the link, e.g. `abc-defg-hij`
# + meetingType - Call type the AM picked; lands in `meeting_type`
# + opportunityId - Salesforce Opportunity Id, for a deal link
# + opportunityDetails - Compact JSON snapshot of the deal, as a raw JSON string
# + accountId - Salesforce Account Id
# + accountName - Account name, for display
# + leadId - Salesforce Lead Id, for an Inbound call
# + leadCompany - Lead's company, for display
# + description - Description the AM typed on the add-on's review card
# + linkedBy - Email of the AM who clicked Link
# + updatedOn - When the choice was last written (`YYYY-MM-DD HH:MM:SS.ffffff`), set on read;
# the delete matches it so a newer choice is not removed
public type PendingMeetingLink record {|
    string meetingCode;
    string? meetingType = ();
    string? opportunityId = ();
    string? opportunityDetails = ();
    string? accountId = ();
    string? accountName = ();
    string? leadId = ();
    string? leadCompany = ();
    string? description = ();
    string? linkedBy = ();
    string? updatedOn = ();
|};

# [Database] A meeting of a deleted Salesforce Account that has ended: a candidate for the
# account purge. The three file ids are the pre-V6 columns on `meeting`, still read; a
# meeting's later parts are in the part tables.
#
# + meetingId - Auto-increment meeting ID
# + title - Title of the meeting
# + startTime - Start time of the meeting (`yyyy-MM-dd HH:mm:ss`, UTC)
# + opportunityId - Salesforce Opportunity Id the meeting is linked to, if any
# + recordingFileId - Drive file ID of the recording, on the meeting row
# + transcriptFileId - Drive file ID of the transcript, on the meeting row
# + smartNotesFileId - Drive file ID of the smart notes, on the meeting row
public type AccountPurgeCandidate record {|
    int meetingId;
    string title;
    string startTime;
    string? opportunityId;
    string? recordingFileId;
    string? transcriptFileId;
    string? smartNotesFileId;
|};

# [Database] The file ids on a meeting row, read under lock by the account purge.
#
# + recordingFileId - Drive file ID of the recording
# + transcriptFileId - Drive file ID of the transcript
# + smartNotesFileId - Drive file ID of the smart notes
type AccountMeetingFileColumns record {|
    string? recordingFileId;
    string? transcriptFileId;
    string? smartNotesFileId;
|};

# A file reached a meeting while the account purge was deleting it, so the meeting was kept for
# the purge to retry.
public type NewFilesArrived distinct error;
