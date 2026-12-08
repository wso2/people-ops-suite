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

# Build query to retrieve meeting types.
#
# + domain - Domain of the meeting
# + return - sql:ParameterizedQuery - Select query for the meeting_types table
isolated function getMeetingTypesQuery(string domain) returns sql:ParameterizedQuery =>
`
    SELECT 
        domain,
        types
    FROM 
        meeting_type
    WHERE
        domain = ${domain}
`;

# Build query to add a meeting.
#
# + meeting - Meeting to be added
# + createdBy - User who is creating the meeting
# + return - sql:ParameterizedQuery - Insert query for the meeting table
isolated function addMeetingQuery(AddMeetingPayload meeting, string createdBy) returns sql:ParameterizedQuery =>
`
    INSERT INTO meeting
    (
        title, 
        google_event_id, 
        host, 
        host_bu,
        host_team,
        host_sub_team,
        host_unit,
        event_creator,
        start_time, 
        end_time, 
        wso2_participants,
        is_recurring,
        meeting_status,
        meeting_type,
        created_by, 
        updated_by
    )
    VALUES
    (
        ${meeting.title}, 
        ${meeting.googleEventId}, 
        ${meeting.host}, 
        ${meeting.businessUnit},
        ${meeting.team},
        ${meeting.subTeam},
        ${meeting.unit},
        ${meeting.eventCreator},
        ${meeting.startTime}, 
        ${meeting.endTime}, 
        ${meeting.internalParticipants},
        ${meeting.isRecurring},
        ${ACTIVE},
        ${meeting.meetingType},
        ${createdBy}, 
        ${createdBy}
    )
`;

# Build query to retrieve meetings.
#
# + hostOrInternalParticipant - Filter by host or internal participant  
# + title - Title to filter  
# + host - Host filter
# + searchString - Search String to filter host and title 
# + region - Region filter
# + startTime - Start time filter  
# + endTime - End time filter  
# + internalParticipants - Participants filter
# + echoOnly - Keep only meetings registered by the calendar add-on (Echo)
# + 'limit - Limit of the data  
# + offset - offset of the query
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getMeetingsQuery(string? hostOrInternalParticipant, string? title, string? host, string? searchString, string? region,
        string? startTime, string? endTime, string[]? internalParticipants, boolean echoOnly, int? 'limit, int? offset)
    returns sql:ParameterizedQuery {

    sql:ParameterizedQuery mainQuery = `
            SELECT 
                meeting_id AS 'meetingId',
                title, 
                google_event_id AS 'googleEventId',
                host, 
                DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS 'startTime',
                DATE_FORMAT(end_time, '%Y-%m-%d %H:%i:%s') AS 'endTime',
                wso2_participants as internalParticipants, 
                external_participants AS 'externalParticipants',
                is_recurring AS 'isRecurring',
                meeting_status as meetingStatus,
                -- Selected so a list row carries the same shape as a detail row. Not
                -- required by the mapper -- an unselected field is simply nil -- but it
                -- keeps one record type from meaning two different things depending on
                -- which query loaded it.
                drive_file_id AS 'driveFileId',
                transcript_file_id AS 'transcriptFileId',
                transcript_name AS 'transcriptName',
                smart_notes_file_id AS 'smartNotesFileId',
                meeting_type AS 'meetingType',
                opportunity_id AS 'opportunityId',
                opportunity_details AS 'opportunityDetails',
                account_id AS 'accountId',
                account_name AS 'accountName',
                lead_id AS 'leadId',
                lead_company AS 'leadCompany',
                created_on AS 'createdOn',
                created_by AS 'createdBy',
                updated_on AS 'updatedOn',
                updated_by AS 'updatedBy',
                COUNT(*) OVER() AS totalCount,
                CASE
                    WHEN start_time < UTC_TIMESTAMP() THEN ${PAST}
                    ELSE ${UPCOMING}
                END AS timeStatus
            FROM 
                meeting
    `;

    // Setting the filters based on the meeting object.
    sql:ParameterizedQuery[] filters = [];

    if host is string {
        filters.push(sql:queryConcat(`host = `, `${host}`));
    }
    if region is string {
        filters.push(sql:queryConcat(`host_sub_team = `, `${region}`));
    }
    if hostOrInternalParticipant is string {
        filters.push(sql:queryConcat(
                `(host = ${hostOrInternalParticipant} OR wso2_participants LIKE ${"%" + hostOrInternalParticipant + "%"})`
        ));
    }
    if title is string {
        filters.push(sql:queryConcat(`title LIKE ${"%" + title + "%"}`));
    }
    if internalParticipants is string[] && internalParticipants.length() > 0 {
        boolean first = true;
        sql:ParameterizedQuery internalParticipantsFilter = `(`;
        foreach string participant in internalParticipants {
            if first {
                internalParticipantsFilter = sql:queryConcat(
                        internalParticipantsFilter,
                        `wso2_participants LIKE ${"%" + participant + "%"}`
                );
                first = false;
                continue;
            }
            // If the first participant is already added, add OR for the rest of the participants.
            internalParticipantsFilter = sql:queryConcat(
                    internalParticipantsFilter,
                    ` OR wso2_participants LIKE ${"%" + participant + "%"}`
            );
        }
        internalParticipantsFilter = sql:queryConcat(internalParticipantsFilter, `)`);
        filters.push(internalParticipantsFilter);
    }
    if startTime is string {
        filters.push(sql:queryConcat(`start_time >= ${startTime}`));
    }
    if endTime is string {
        filters.push(sql:queryConcat(`end_time <= ${endTime}`));
    }
    if echoOnly {
        // There is no source column. `space_name` stands in for one: the calendar watcher
        // sets it on every add-on event it registers (the recording pipeline looks meetings
        // up by it), and meetings scheduled through this app's own form never have one.
        filters.push(`space_name IS NOT NULL`);
    }
    if searchString is string {
        // One box, several columns.
        // `account_name` covers account-linked meetings. Opportunity-linked ones have
        // no account row (see calendar_watch_service): their customer lives inside the
        // opportunity_details JSON. Lead-linked (Inbound) meetings carry `lead_company`.
        // `meeting_type` matches the STORED value (`monthly_weekly`),
        string pattern = "%" + searchString + "%";
        filters.push(sql:queryConcat(`(
            host LIKE ${pattern}
            OR title LIKE ${pattern}
            OR account_name LIKE ${pattern}
            OR lead_company LIKE ${pattern}
            OR meeting_type LIKE ${pattern}
            OR opportunity_details ->> '$.customerName' LIKE ${pattern}
        )`));
    }

    // Building the WHERE clause.
    mainQuery = buildSqlSelectQuery(mainQuery, filters);

    // Sorting the result by created_on.
    mainQuery = sql:queryConcat(mainQuery, ` ORDER BY start_time DESC`);

    // Setting the limit and offset.
    if 'limit is int {
        mainQuery = sql:queryConcat(mainQuery, ` LIMIT ${'limit}`);
        if offset is int {
            mainQuery = sql:queryConcat(mainQuery, ` OFFSET ${offset}`);
        }
    } else {
        mainQuery = sql:queryConcat(mainQuery, ` LIMIT 100`);
    }

    return mainQuery;
}

# Build query to retrieve a specific meeting.
#
# + meetingId - ID of the meeting to retrieve
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getMeetingQuery(int meetingId) returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_id AS 'meetingId',
        title, 
        google_event_id AS 'googleEventId',
        host, 
        event_creator as 'eventCreator',
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS 'startTime',
        DATE_FORMAT(end_time, '%Y-%m-%d %H:%i:%s') AS 'endTime',
        wso2_participants as internalParticipants, 
        external_participants AS 'externalParticipants',
        is_recurring AS 'isRecurring', 
        meeting_status as meetingStatus,
        drive_file_id AS 'driveFileId',
        transcript_file_id AS 'transcriptFileId',
        transcript_name AS 'transcriptName',
        smart_notes_file_id AS 'smartNotesFileId',
        meeting_type AS 'meetingType',
        opportunity_id AS 'opportunityId',
        opportunity_details AS 'opportunityDetails',
        account_id AS 'accountId',
        account_name AS 'accountName',
        lead_id AS 'leadId',
        lead_company AS 'leadCompany',
        created_on AS 'createdOn',
        created_by AS 'createdBy',
        updated_on AS 'updatedOn',
        updated_by AS 'updatedBy',
        CASE
            WHEN start_time < UTC_TIMESTAMP() THEN ${PAST}
            ELSE ${UPCOMING}
        END AS timeStatus
    FROM 
        meeting
    WHERE
        meeting_id = ${meetingId}
`;

# Build query to update the meetingStatus.
#
# + meetingId - ID of the meeting to cancel
# + return - sql:ParameterizedQuery - Update query for the meeting table
isolated function cancelMeetingStatusQuery(int meetingId) returns sql:ParameterizedQuery =>
`
    UPDATE 
        meeting
    SET 
        meeting_status = ${CANCELLED}
    WHERE 
        meeting_id = ${meetingId};
`;

# Build query to count meetings grouped by Month.
#
# + startTime - Start of the range
# + endTime - End of the range
# + region - Region filter
# + return - sql:ParameterizedQuery
isolated function getMonthlyScheduledCountsQuery(string startTime, string endTime, string? region)
    returns sql:ParameterizedQuery {
    sql:ParameterizedQuery query = `
        SELECT 
            DATE_FORMAT(start_time, '%Y-%m') as month_key,
            COUNT(*) as count
        FROM meeting
        WHERE 
            meeting_status = ${ACTIVE} AND
            start_time >= ${startTime} AND
            start_time < ${endTime}
    `;

    if region is string {
        query = sql:queryConcat(query, ` AND host_sub_team = ${region}`);
    }
    query = sql:queryConcat(query, ` 
        GROUP BY 
            DATE_FORMAT(start_time, '%Y-%m')
    `);

    return query;
}

# Build query to count meetings grouped by the meeting_type column.
#
# + startTime - Start of the range
# + endTime - End of the range
# + region - Region filter
# + return - sql:ParameterizedQuery
isolated function countMeetingTypesQuery(string startTime, string endTime, string? region) 
    returns sql:ParameterizedQuery {
    sql:ParameterizedQuery query = `
        SELECT 
            meeting_type,
            COUNT(*) as count
        FROM meeting
        WHERE 
            meeting_status = ${ACTIVE} AND
            start_time >= ${startTime} AND
            start_time < ${endTime} AND
            meeting_type IS NOT NULL
    `;
    if region is string {
        query = sql:queryConcat(query, ` AND host_sub_team = ${region}`);
    }
    query = sql:queryConcat(query, ` 
        GROUP BY 
            meeting_type
        ORDER BY 
            count DESC
    `);

    return query;
}

# Build query to count meetings grouped by Host.
#
# + startTime - Start of the range
# + endTime - End of the range
# + region - Region filter
# + return - sql:ParameterizedQuery
isolated function countMeetingsByHostQuery(string startTime, string endTime , string? region) returns sql:ParameterizedQuery {
    sql:ParameterizedQuery query = `
    SELECT 
        host,
        host_team AS team,
        host_sub_team AS subTeam,
        COUNT(*) as count
    FROM meeting
    WHERE 
        meeting_status = ${ACTIVE} AND
        start_time >= ${startTime} AND
        start_time < ${endTime}
    `;
    if region is string {
        query = sql:queryConcat(query, ` AND host_sub_team = ${region}`);
    }
    query = sql:queryConcat(query,`
        GROUP BY 
        host,
        host_team,
        host_sub_team
    `);
    return  query;
}

# Build query to retrieve the meeting titles by region within a date range.
# 
# + startTime - Start of the range
# + endTime - End of the range
# + region - Region filter
# + return - sql:ParameterizedQuery
isolated function meetingTitlesByRegionsQuery(string startTime, string endTime, string region)
    returns sql:ParameterizedQuery =>
`
    SELECT
        title
    FROM
        meeting
    WHERE
        host_sub_team = ${region} AND
        start_time >= ${startTime} AND
        start_time < ${endTime} AND
        meeting_status = ${ACTIVE}
`;

# Build an atomic insert-or-update query for an auto-recorded meeting row, keyed by the
# space_name UNIQUE constraint. MySQL's ON DUPLICATE KEY UPDATE does the "does this
# already exist" check and the write as one uninterruptible operation, closing the race
# window a separate select-then-branch would have. meeting_id = LAST_INSERT_ID(meeting_id)
# is a standard trick so the existing row's ID is still returned correctly even when the
# duplicate-key path (update, not insert) is the one that runs.
#
# + payload - Details to write
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Upsert query for the meeting table
isolated function upsertMeetRecordingQuery(MeetRecordingPayload payload, string actor) returns sql:ParameterizedQuery =>
`
    INSERT INTO meeting
    (
        title,
        space_name,
        google_event_id,
        host,
        event_creator,
        start_time,
        end_time,
        wso2_participants,
        external_participants,
        recording_state,
        drive_file_id,
        opportunity_id,
        opportunity_details,
        meeting_status,
        created_by,
        updated_by
    )
    SELECT
        ${payload.title},
        ${payload.spaceName},
        ${payload.googleEventId},
        ${payload.organizer},
        ${payload.organizer},
        ${payload.startTime},
        ${payload.endTime},
        ${payload.internalParticipants},
        ${payload.externalParticipants},
        ${payload.recordingState},
        ${payload.driveFileId},
        ${payload.opportunityId},
        ${payload.opportunityDetails},
        ${ACTIVE},
        ${actor},
        ${actor}
    FROM DUAL
    -- A purged meeting's space is never registered again: the Calendar event is kept, and a
    -- later change to it must not bring the customer's meeting back (MeetApp V8).
    WHERE NOT EXISTS (SELECT 1 FROM purged_meeting_space WHERE space_name = ${payload.spaceName})
    ON DUPLICATE KEY UPDATE
        meeting_id = LAST_INSERT_ID(meeting_id),
        title = VALUES(title),
        google_event_id = VALUES(google_event_id),
        host = VALUES(host),
        event_creator = VALUES(event_creator),
        start_time = VALUES(start_time),
        end_time = VALUES(end_time),
        wso2_participants = VALUES(wso2_participants),
        external_participants = VALUES(external_participants),
        recording_state = VALUES(recording_state),
        drive_file_id = VALUES(drive_file_id),
        opportunity_id = VALUES(opportunity_id),
        opportunity_details = VALUES(opportunity_details),
        updated_by = VALUES(updated_by)
`;

# Build an insert-or-refresh query for calendar-watch's own registration of an event,
# keyed the same way as upsertMeetRecordingQuery. Deliberately does NOT overwrite
# recording_state/drive_file_id on the duplicate-key (update) path -- calendar-watch can
# be notified again about an event it already registered (e.g. attaching a recording is
# itself a calendar-event edit, which triggers another change notification), and blindly
# resetting those two columns back to their initial values would erase progress
# processRecordingReady() already made. They're still set correctly on a genuine first
# insert, since VALUES(...) in the INSERT list still applies then.
#
# + payload - Details to write
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Insert-or-refresh query for the meeting table
isolated function registerMeetRecordingQuery(MeetRecordingPayload payload, string actor) returns sql:ParameterizedQuery =>
`
    INSERT INTO meeting
    (
        title,
        space_name,
        google_event_id,
        host,
        event_creator,
        start_time,
        end_time,
        wso2_participants,
        external_participants,
        recording_state,
        drive_file_id,
        opportunity_id,
        opportunity_details,
        meeting_type,
        account_id,
        account_name,
        lead_id,
        lead_company,
        meeting_status,
        created_by,
        updated_by
    )
    SELECT
        ${payload.title},
        ${payload.spaceName},
        ${payload.googleEventId},
        ${payload.organizer},
        ${payload.organizer},
        ${payload.startTime},
        ${payload.endTime},
        ${payload.internalParticipants},
        ${payload.externalParticipants},
        ${payload.recordingState},
        ${payload.driveFileId},
        ${payload.opportunityId},
        ${payload.opportunityDetails},
        ${payload.meetingType},
        ${payload.accountId},
        ${payload.accountName},
        ${payload.leadId},
        ${payload.leadCompany},
        ${ACTIVE},
        ${actor},
        ${actor}
    FROM DUAL
    -- A purged meeting's space is never registered again: the Calendar event is kept, and a
    -- later change to it must not bring the customer's meeting back (MeetApp V8).
    WHERE NOT EXISTS (SELECT 1 FROM purged_meeting_space WHERE space_name = ${payload.spaceName})
    ON DUPLICATE KEY UPDATE
        meeting_id = LAST_INSERT_ID(meeting_id),
        title = VALUES(title),
        google_event_id = VALUES(google_event_id),
        host = VALUES(host),
        event_creator = VALUES(event_creator),
        start_time = VALUES(start_time),
        end_time = VALUES(end_time),
        wso2_participants = VALUES(wso2_participants),
        external_participants = VALUES(external_participants),
        opportunity_id = IF(VALUES(opportunity_id) IS NULL, opportunity_id, VALUES(opportunity_id)),
        opportunity_details = IF(VALUES(opportunity_id) IS NULL, opportunity_details, VALUES(opportunity_details)),
        -- Same guard the opportunity columns use: a later poll that could not read the
        -- organizer's copy of the event arrives with these NULL, and must not wipe what an
        -- earlier poll already learned.
        meeting_type = IF(VALUES(meeting_type) IS NULL, meeting_type, VALUES(meeting_type)),
        account_id = IF(VALUES(account_id) IS NULL, account_id, VALUES(account_id)),
        account_name = IF(VALUES(account_id) IS NULL, account_name, VALUES(account_name)),
        lead_id = IF(VALUES(lead_id) IS NULL, lead_id, VALUES(lead_id)),
        lead_company = IF(VALUES(lead_id) IS NULL, lead_company, VALUES(lead_company)),
        updated_by = VALUES(updated_by)
`;

# Build query to fetch the stored Calendar-watch sync token.
#
# + return - sql:ParameterizedQuery - Select query for the calendar_watch_state table
isolated function getSyncTokenQuery() returns sql:ParameterizedQuery =>
`
    SELECT sync_token AS syncToken FROM calendar_watch_state WHERE id = 1
`;

# Build query to store the Calendar-watch sync token for the next poll.
#
# + syncToken - Token to store
# + return - sql:ParameterizedQuery - Update query for the calendar_watch_state table
isolated function setSyncTokenQuery(string syncToken) returns sql:ParameterizedQuery =>
`
    UPDATE calendar_watch_state SET sync_token = ${syncToken} WHERE id = 1
`;

# Build query to fetch an auto-recorded meeting row by its space name.
#
# + spaceName - Resource name of the Meet space
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getMeetRecordingBySpaceNameQuery(string spaceName) returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_id AS meetingId,
        space_name AS spaceName,
        title,
        google_event_id AS googleEventId,
        host AS organizer,
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS startTime,
        DATE_FORMAT(end_time, '%Y-%m-%d %H:%i:%s') AS endTime,
        wso2_participants AS internalParticipants,
        external_participants AS externalParticipants,
        recording_state AS recordingState,
        drive_file_id AS driveFileId,
        opportunity_id AS opportunityId,
        opportunity_details AS opportunityDetails,
        account_id AS accountId,
        transcript_state AS transcriptState,
        transcript_file_id AS transcriptFileId,
        transcript_name AS transcriptName,
        smart_notes_state AS smartNotesState,
        smart_notes_file_id AS smartNotesFileId,
        call_activity_id AS callActivityId,
        meeting_type AS meetingType,
        lead_id AS leadId
    FROM meeting
    WHERE space_name = ${spaceName}
`;

# Build a narrow update for just the transcript columns of an existing meeting row, keyed
# by space_name. Deliberately separate from upsertMeetRecordingQuery/
# registerMeetRecordingQuery
#
# + spaceName - Resource name of the Meet space, the lookup key
# + transcriptState - New transcript processing state
# + transcriptFileId - Drive file ID (Google Doc) of the transcript, once resolved
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Update query for the meeting table
isolated function updateMeetTranscriptQuery(string spaceName, RecordingState transcriptState,
        string? transcriptFileId, string? transcriptName, string actor) returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET
        transcript_state = ${transcriptState},
        transcript_file_id = ${transcriptFileId},
        -- Kept only when supplied: a FAILED write arrives without one, and must not erase
        -- the name an earlier successful notification stored.
        transcript_name = IF(${transcriptName} IS NULL, transcript_name, ${transcriptName}),
        updated_by = ${actor}
    WHERE space_name = ${spaceName}
`;

# Build a narrow update for just the smart-notes columns of an existing meeting row, keyed
# by space_name. Same rationale as updateMeetTranscriptQuery -- a separate Google Doc
# artifact, tracked independently, never folded into the recording/transcript writes.
#
# + spaceName - Resource name of the Meet space, the lookup key
# + smartNotesState - New smart-notes processing state
# + smartNotesFileId - Drive file ID (Google Doc) of the smart notes, once resolved
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Update query for the meeting table
isolated function updateMeetSmartNotesQuery(string spaceName, RecordingState smartNotesState,
        string? smartNotesFileId, string actor) returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET
        smart_notes_state = ${smartNotesState},
        smart_notes_file_id = ${smartNotesFileId},
        updated_by = ${actor}
    WHERE space_name = ${spaceName}
`;
# Build the conditional claim for the one-shot Salesforce call-activity logging, keyed by
# space_name.
#
# `AND call_activity_id IS NULL` is the whole point: the recording, transcript and
# smart-notes notifications arrive independently and Pub/Sub may redeliver any of them, so
# more than one run can find all three states ATTACHED and try to log the same call. MySQL
# applies the predicate and the write as one atomic statement, so exactly one of those runs
# sees a non-zero affected-row count and proceeds; the rest see zero and stand down. A
# select-then-write in Ballerina would leave a window between the two where both runs still
# believe they won.
#
# + spaceName - Resource name of the Meet space, the lookup key
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Conditional update for the meeting table
isolated function claimCallActivityQuery(string spaceName, string actor) returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET
        call_activity_id = ${CALL_ACTIVITY_CLAIMED},
        updated_by = ${actor}
    WHERE space_name = ${spaceName} AND call_activity_id IS NULL
`;

# Build the update that replaces the claim sentinel with the real Salesforce activity Id,
# once the activity has actually been created.
#
# + spaceName - Resource name of the Meet space, the lookup key
# + callActivityId - Salesforce Id of the created activity
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Update query for the meeting table
isolated function setCallActivityIdQuery(string spaceName, string callActivityId, string actor)
        returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET
        call_activity_id = ${callActivityId},
        updated_by = ${actor}
    WHERE space_name = ${spaceName}
`;

# Build the update that hands the claim back when the activity could not be created.
#
# Scoped to rows still holding the sentinel so a release can never wipe a real activity Id
# -- without that guard, a late failure path could clear an Id a successful run had already
# written, and the next notification would log the call a second time.
#
# + spaceName - Resource name of the Meet space, the lookup key
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Conditional update for the meeting table
isolated function releaseCallActivityClaimQuery(string spaceName, string actor) returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET
        call_activity_id = NULL,
        updated_by = ${actor}
    WHERE space_name = ${spaceName} AND call_activity_id = ${CALL_ACTIVITY_CLAIMED}
`;

# Build query to find recent Inbound meetings with no lead link stored, oldest id first,
# after a cursor. Only add-on meetings (with a Meet space) qualify.
#
# + inboundMeetingType - The `meeting_type` the add-on stores for an Inbound call
# + days - How far back to look, by start time
# + afterMeetingId - Only meetings with a larger id (the cursor)
# + 'limit - Most rows to return
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getLeadBackfillCandidatesQuery(string inboundMeetingType, int days, int afterMeetingId,
        int 'limit) returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_id AS meetingId,
        space_name AS spaceName,
        title,
        google_event_id AS googleEventId,
        host AS organizer,
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS startTime
    FROM meeting
    WHERE meeting_type = ${inboundMeetingType}
        AND space_name IS NOT NULL
        AND lead_id IS NULL
        AND start_time >= UTC_TIMESTAMP() - INTERVAL ${days} DAY
        AND meeting_id > ${afterMeetingId}
    ORDER BY meeting_id
    LIMIT ${'limit}
`;

# Build query to store a meeting's lead link. Only fills a row that has none, so it can
# never overwrite a link the calendar watcher stored.
#
# + meetingId - Meeting to update
# + leadId - Salesforce Lead id
# + leadCompany - The lead's company, if known
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Update query for the meeting table
isolated function setMeetingLeadQuery(int meetingId, string leadId, string? leadCompany, string actor)
    returns sql:ParameterizedQuery =>
`
    UPDATE meeting
    SET lead_id = ${leadId},
        lead_company = ${leadCompany},
        updated_by = ${actor}
    WHERE meeting_id = ${meetingId}
        AND lead_id IS NULL
`;

# The table holding one kind of part, and that table's Meet-name column. Identifiers cannot be
# bound as parameters, so each is a fixed literal picked here -- never text from a caller.
#
# + kind - Which kind of part
# + return - [table, name column]
isolated function partTable(PartKind kind) returns [sql:ParameterizedQuery, sql:ParameterizedQuery] {
    match kind {
        RECORDING_PART => {
            return [`meeting_recording`, `recording_name`];
        }
        TRANSCRIPT_PART => {
            return [`meeting_transcript`, `transcript_name`];
        }
    }
    return [`meeting_smart_note`, `smart_note_name`];
}

# The SELECT list shared by every part read, shaped as MeetingPart.
#
# + nameColumn - The kind's Meet-name column, from partTable
# + return - sql:ParameterizedQuery - SELECT clause, ending before FROM
isolated function partSelect(sql:ParameterizedQuery nameColumn) returns sql:ParameterizedQuery =>
    sql:queryConcat(`
    SELECT
        id,
        meeting_id AS meetingId,
        `, nameColumn, ` AS name,
        conference_record AS conferenceRecord,
        drive_file_id AS driveFileId,
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS startTime,
        DATE_FORMAT(end_time, '%Y-%m-%d %H:%i:%s') AS endTime,
        state
    `);

# Build an atomic insert-or-update for one part, keyed by the UNIQUE Meet name -- so a
# redelivered notification updates its own row and never a sibling part's. A value that is
# NULL on the update path (a FAILED write before the times were known, say) keeps what an
# earlier write stored rather than erasing it.
#
# + kind - Which kind of part
# + payload - Details to write
# + startTime - Part start, already in the DB's `yyyy-MM-dd HH:mm:ss` UTC form
# + endTime - Part end, same form
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Upsert query for the kind's table
isolated function upsertMeetingPartQuery(PartKind kind, MeetingPartPayload payload, string? startTime,
        string? endTime, string actor) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(`INSERT INTO `, partTableName, ` (meeting_id, `, nameColumn, `, conference_record, drive_file_id,
            start_time, end_time, state, created_by, updated_by)
        -- Read from the meeting row, not VALUES: the read takes a shared lock on it, so this
        -- waits while the account purge deletes the meeting, and then writes nothing. The
        -- part table's columns are qualified below, since meeting has columns of the same names.
        SELECT ${payload.meetingId}, ${payload.name}, ${payload.conferenceRecord}, ${payload.driveFileId},
            ${startTime}, ${endTime}, ${payload.state}, ${actor}, ${actor}
        FROM meeting
        WHERE meeting.meeting_id = ${payload.meetingId}
        ON DUPLICATE KEY UPDATE
            `, partTableName, `.conference_record = IF(VALUES(conference_record) IS NULL,
                `, partTableName, `.conference_record, VALUES(conference_record)),
            `, partTableName, `.drive_file_id = VALUES(drive_file_id),
            `, partTableName, `.start_time = IF(VALUES(start_time) IS NULL, `, partTableName, `.start_time,
                VALUES(start_time)),
            `, partTableName, `.end_time = IF(VALUES(end_time) IS NULL, `, partTableName, `.end_time,
                VALUES(end_time)),
            `, partTableName, `.state = VALUES(state),
            `, partTableName, `.updated_by = VALUES(updated_by)`);
}

# Build the update that gives a part copied in by the V6 migration its real Meet name, found
# by the meeting and its file. Only touches a row still carrying the placeholder, so it can
# never rename a part that already has a real name.
#
# + kind - Which kind of part
# + payload - The real name and details for the same file
# + startTime - Part start, DB form
# + endTime - Part end, DB form
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Conditional update for the kind's table
isolated function adoptLegacyPartQuery(PartKind kind, MeetingPartPayload payload, string? startTime,
        string? endTime, string actor) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(`UPDATE `, partTableName, ` SET `, nameColumn, ` = ${payload.name},
            conference_record = ${payload.conferenceRecord},
            start_time = ${startTime},
            end_time = ${endTime},
            updated_by = ${actor}
        WHERE meeting_id = ${payload.meetingId}
            AND drive_file_id = ${payload.driveFileId}
            AND `, nameColumn, ` LIKE ${LEGACY_PART_PREFIX + "%"}
        LIMIT 1`);
}

# Build query to fetch one part by its Meet name.
#
# + kind - Which kind of part
# + name - Meet's resource name
# + return - sql:ParameterizedQuery - Select query for the kind's table
isolated function getMeetingPartByNameQuery(PartKind kind, string name) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(partSelect(nameColumn), ` FROM `, partTableName, ` WHERE `, nameColumn, ` = ${name}`);
}

# Build query to fetch one part of a meeting by its id. Scoped to the meeting so a part id
# from another meeting is simply not found.
#
# + kind - Which kind of part
# + meetingId - Meeting the part must belong to
# + partId - The part's row id
# + return - sql:ParameterizedQuery - Select query for the kind's table
isolated function getMeetingPartQuery(PartKind kind, int meetingId, int partId) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(partSelect(nameColumn), ` FROM `, partTableName,
            ` WHERE meeting_id = ${meetingId} AND id = ${partId}`);
}

# Build query to fetch every part of one kind for a meeting, in the order they happened.
# Parts with Meet times sort by them. Parts without (older than Meet's 30 days, or copied in
# by V6 and not yet backfilled) sort by their place among the event's attachments, which is
# the order they arrived in, and come first: a meeting has either kind, rarely both.
#
# + kind - Which kind of part
# + meetingId - The meeting
# + return - sql:ParameterizedQuery - Select query for the kind's table
isolated function getMeetingPartsQuery(PartKind kind, int meetingId) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(partSelect(nameColumn), ` FROM `, partTableName, ` WHERE meeting_id = ${meetingId}
        ORDER BY start_time IS NOT NULL, start_time, attachment_order IS NULL, attachment_order, id`);
}

# Build the update recording where a meeting's file sits among the calendar event's
# attachments.
#
# + kind - Which kind of part
# + meetingId - The meeting
# + driveFileId - The file
# + attachmentOrder - Its position among the event's attachments, from 0
# + actor - User performing the write
# + return - sql:ParameterizedQuery - Update query for the kind's table
isolated function setPartAttachmentOrderQuery(PartKind kind, int meetingId, string driveFileId, int attachmentOrder,
        string actor) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, _] = partTable(kind);
    return sql:queryConcat(`UPDATE `, partTableName, ` SET attachment_order = ${attachmentOrder},
            updated_by = ${actor}
        WHERE meeting_id = ${meetingId} AND drive_file_id = ${driveFileId}`);
}

# Build query to fetch a meeting's part of one kind that uses the given file, in any state,
# preferring an ATTACHED one.
#
# + kind - Which kind of part
# + meetingId - The meeting
# + driveFileId - The file
# + return - sql:ParameterizedQuery - Select query for the kind's table
isolated function getMeetingPartByFileQuery(PartKind kind, int meetingId, string driveFileId)
        returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, nameColumn] = partTable(kind);
    return sql:queryConcat(partSelect(nameColumn), ` FROM `, partTableName, ` WHERE meeting_id = ${meetingId}
        AND drive_file_id = ${driveFileId}
        ORDER BY state = ${ATTACHED} DESC, id
        LIMIT 1`);
}

# Build query counting a meeting's ATTACHED parts of one kind that use the given file -- how a
# transcript and smart notes sharing one Google Doc are told apart from two separate files.
#
# + kind - Which kind of part
# + meetingId - The meeting
# + driveFileId - The file
# + return - sql:ParameterizedQuery - Count query for the kind's table
isolated function countAttachedPartsWithFileQuery(PartKind kind, int meetingId, string driveFileId)
        returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, _] = partTable(kind);
    return sql:queryConcat(`SELECT COUNT(*) AS total FROM `, partTableName, ` WHERE meeting_id = ${meetingId}
        AND drive_file_id = ${driveFileId} AND state = ${ATTACHED}`);
}

# Build query to find recent add-on meetings for the parts backfill, oldest id first, after a
# cursor. Only meetings that have already started, and only ones still active.
#
# + days - How far back to look, by start time
# + afterMeetingId - Only meetings with a larger id (the cursor)
# + 'limit - Most rows to return
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getPartsBackfillCandidatesQuery(int days, int afterMeetingId, int 'limit)
        returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_id AS meetingId,
        space_name AS spaceName,
        title,
        google_event_id AS googleEventId,
        host AS organizer,
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS startTime,
        DATE_FORMAT(end_time, '%Y-%m-%d %H:%i:%s') AS endTime
    FROM meeting
    WHERE space_name IS NOT NULL
        AND meeting_status = ${ACTIVE}
        AND start_time >= UTC_TIMESTAMP() - INTERVAL ${days} DAY
        AND start_time <= UTC_TIMESTAMP()
        AND meeting_id > ${afterMeetingId}
    ORDER BY meeting_id
    LIMIT ${'limit}
`;

# Build query to save the AM's link choice for a Meet code. Linking again before the save
# (a different deal, the same link) replaces the whole choice, so a field the new choice
# leaves empty is cleared rather than kept from the old one.
#
# + link - The choice to save
# + return - sql:ParameterizedQuery - Upsert query for the pending_meeting_link table
isolated function upsertPendingMeetingLinkQuery(PendingMeetingLink link) returns sql:ParameterizedQuery =>
`
    INSERT INTO pending_meeting_link
    (
        meeting_code,
        meeting_type,
        opportunity_id,
        opportunity_details,
        account_id,
        account_name,
        lead_id,
        lead_company,
        description,
        linked_by
    )
    VALUES
    (
        ${link.meetingCode},
        ${link.meetingType},
        ${link.opportunityId},
        ${link.opportunityDetails},
        ${link.accountId},
        ${link.accountName},
        ${link.leadId},
        ${link.leadCompany},
        ${link.description},
        ${link.linkedBy}
    )
    ON DUPLICATE KEY UPDATE
        meeting_type = VALUES(meeting_type),
        opportunity_id = VALUES(opportunity_id),
        opportunity_details = VALUES(opportunity_details),
        account_id = VALUES(account_id),
        account_name = VALUES(account_name),
        lead_id = VALUES(lead_id),
        lead_company = VALUES(lead_company),
        description = VALUES(description),
        linked_by = VALUES(linked_by),
        -- Explicit: ON UPDATE only fires when a value changes, and linking the same choice
        -- again must still count as a fresh write for the stale cleanup and the delete check.
        updated_on = CURRENT_TIMESTAMP(6)
`;

# Build query to read the AM's link choice for a Meet code.
#
# + meetingCode - Meet code from the link
# + return - sql:ParameterizedQuery - Select query for the pending_meeting_link table
isolated function getPendingMeetingLinkQuery(string meetingCode) returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_code AS meetingCode,
        meeting_type AS meetingType,
        opportunity_id AS opportunityId,
        opportunity_details AS opportunityDetails,
        account_id AS accountId,
        account_name AS accountName,
        lead_id AS leadId,
        lead_company AS leadCompany,
        description,
        linked_by AS linkedBy,
        DATE_FORMAT(updated_on, '%Y-%m-%d %H:%i:%s.%f') AS updatedOn
    FROM pending_meeting_link
    WHERE meeting_code = ${meetingCode}
`;

# Build query to delete the AM's link choice for a Meet code, once the meeting is registered.
# Only the version that was read is deleted: a choice rewritten in between (a later Link
# click) has a newer `updated_on` and is kept.
#
# + link - The choice as it was read, with its `updatedOn`
# + return - sql:ParameterizedQuery - Delete query for the pending_meeting_link table
isolated function deletePendingMeetingLinkQuery(PendingMeetingLink link) returns sql:ParameterizedQuery =>
`
    DELETE FROM pending_meeting_link
    WHERE meeting_code = ${link.meetingCode}
        AND DATE_FORMAT(updated_on, '%Y-%m-%d %H:%i:%s.%f') = ${link.updatedOn}
`;

# Build query to delete link choices that were never matched to a saved event (the draft was
# discarded), by when they were last written.
#
# + days - Age, in days, after which an unmatched choice is deleted
# + return - sql:ParameterizedQuery - Delete query for the pending_meeting_link table
isolated function deleteStalePendingMeetingLinksQuery(int days) returns sql:ParameterizedQuery =>
`
    DELETE FROM pending_meeting_link
    WHERE updated_on < UTC_TIMESTAMP(6) - INTERVAL ${days} DAY
`;

# Build query to find a Salesforce Account's meetings that have ended, oldest id first, after a
# cursor, for the account purge. Cancelled meetings are included: their rows still name the
# customer. A meeting that has not ended yet is left out, since Meet may still be writing its
# files.
#
# + accountId - Salesforce Account Id
# + cutoff - Meetings that ended at or before this time (`yyyy-MM-dd HH:mm:ss`, UTC)
# + afterMeetingId - Only meetings with a larger id (the cursor)
# + 'limit - Most rows to return
# + return - sql:ParameterizedQuery - Select query for the meeting table
isolated function getAccountPurgeCandidatesQuery(string accountId, string cutoff, int afterMeetingId, int 'limit)
        returns sql:ParameterizedQuery =>
`
    SELECT
        meeting_id AS meetingId,
        title,
        DATE_FORMAT(start_time, '%Y-%m-%d %H:%i:%s') AS startTime,
        opportunity_id AS opportunityId,
        drive_file_id AS recordingFileId,
        transcript_file_id AS transcriptFileId,
        smart_notes_file_id AS smartNotesFileId
    FROM meeting
    WHERE account_id = ${accountId}
        AND end_time <= ${cutoff}
        AND meeting_id > ${afterMeetingId}
    ORDER BY meeting_id
    LIMIT ${'limit}
`;

# Build query to count a Salesforce Account's meetings that have not ended yet, which the
# account purge leaves in place.
#
# + accountId - Salesforce Account Id
# + cutoff - The same cutoff the batch selected meetings with, so no meeting falls between
# + return - sql:ParameterizedQuery - Count query for the meeting table
isolated function countAccountUpcomingMeetingsQuery(string accountId, string cutoff) returns sql:ParameterizedQuery =>
`
    SELECT COUNT(*) AS total
    FROM meeting
    WHERE account_id = ${accountId}
        AND end_time > ${cutoff}
`;

# Build query to read the database's current UTC time, the cutoff of one purge batch.
#
# + return - sql:ParameterizedQuery - Select query
isolated function getUtcNowQuery() returns sql:ParameterizedQuery =>
    `SELECT DATE_FORMAT(UTC_TIMESTAMP(), '%Y-%m-%d %H:%i:%s') AS now`;

# Build query to lock one of a Salesforce Account's meetings for its purge, reading the file
# ids on its row. Part writes (upsertMeetingPartQuery) read this row with a shared lock, so
# they wait until the purge commits and then find the meeting gone.
#
# + meetingId - The meeting
# + accountId - Salesforce Account Id the meeting must belong to
# + return - sql:ParameterizedQuery - Locking select on the meeting table
isolated function lockAccountMeetingQuery(int meetingId, string accountId) returns sql:ParameterizedQuery =>
`
    SELECT
        drive_file_id AS recordingFileId,
        transcript_file_id AS transcriptFileId,
        smart_notes_file_id AS smartNotesFileId
    FROM meeting
    WHERE meeting_id = ${meetingId}
        AND account_id = ${accountId}
    FOR UPDATE
`;

# Build query to read the Drive files of one kind of a meeting's parts. The account purge reads
# it after locking the meeting row, so no part write can be in flight; it is not a locking read,
# so it does not hold up other meetings' parts.
#
# + kind - Which kind of part
# + meetingId - The meeting
# + return - sql:ParameterizedQuery - Select query on the kind's table
isolated function meetingPartFilesQuery(PartKind kind, int meetingId) returns sql:ParameterizedQuery {
    [sql:ParameterizedQuery, sql:ParameterizedQuery] [partTableName, _] = partTable(kind);
    return sql:queryConcat(`SELECT drive_file_id AS driveFileId FROM `, partTableName,
            ` WHERE meeting_id = ${meetingId}`);
}

# Build query to check whether a meeting row exists.
#
# + meetingId - The meeting
# + return - sql:ParameterizedQuery - Count query for the meeting table
isolated function countMeetingQuery(int meetingId) returns sql:ParameterizedQuery =>
    `SELECT COUNT(*) AS total FROM meeting WHERE meeting_id = ${meetingId}`;

# Build query to remember a purged meeting's Meet space, before its row is deleted. The
# account is matched, as in the delete.
#
# + meetingId - The meeting
# + accountId - Salesforce Account Id the meeting must belong to
# + return - sql:ParameterizedQuery - Insert query for the purged_meeting_space table
isolated function markPurgedMeetingSpaceQuery(int meetingId, string accountId) returns sql:ParameterizedQuery =>
`
    INSERT IGNORE INTO purged_meeting_space (space_name)
    SELECT space_name
    FROM meeting
    WHERE meeting_id = ${meetingId}
        AND account_id = ${accountId}
        AND space_name IS NOT NULL
`;

# Build query to check whether a Meet space belonged to a purged meeting.
#
# + spaceName - Meet space resource name
# + return - sql:ParameterizedQuery - Count query for the purged_meeting_space table
isolated function countPurgedMeetingSpaceQuery(string spaceName) returns sql:ParameterizedQuery =>
    `SELECT COUNT(*) AS total FROM purged_meeting_space WHERE space_name = ${spaceName}`;

# Build query to delete one of a Salesforce Account's meetings. The part tables' rows go with
# it (ON DELETE CASCADE). The account is matched too, so an id can never delete another
# customer's meeting.
#
# + meetingId - The meeting
# + accountId - Salesforce Account Id the meeting must belong to
# + return - sql:ParameterizedQuery - Delete query for the meeting table
isolated function deleteAccountMeetingQuery(int meetingId, string accountId) returns sql:ParameterizedQuery =>
`
    DELETE FROM meeting
    WHERE meeting_id = ${meetingId}
        AND account_id = ${accountId}
`;

# Build query to read the Opportunity ids of a Salesforce Account's unmatched link choices.
#
# + accountId - Salesforce Account Id
# + return - sql:ParameterizedQuery - Select query for the pending_meeting_link table
isolated function getAccountPendingLinkOpportunitiesQuery(string accountId) returns sql:ParameterizedQuery =>
`
    SELECT DISTINCT opportunity_id AS opportunityId
    FROM pending_meeting_link
    WHERE account_id = ${accountId}
        AND opportunity_id IS NOT NULL
`;

# Build query to delete a Salesforce Account's unmatched link choices.
#
# + accountId - Salesforce Account Id
# + return - sql:ParameterizedQuery - Delete query for the pending_meeting_link table
isolated function deleteAccountPendingLinksQuery(string accountId) returns sql:ParameterizedQuery =>
`
    DELETE FROM pending_meeting_link
    WHERE account_id = ${accountId}
`;
