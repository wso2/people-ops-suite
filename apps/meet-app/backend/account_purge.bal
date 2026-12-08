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
import meet_app.database;
import meet_app.driveservice;
import meet_app.echobackend;

import ballerina/log;

# Whether a value is a Salesforce record id: 15 case-sensitive characters, or 18 with the
# case-insensitive suffix. Checked before the id reaches a query or another service's URL.
#
# + id - The value to check
# + return - true for a well-formed id
isolated function isSalesforceId(string id) returns boolean =>
    re `[a-zA-Z0-9]{15}([a-zA-Z0-9]{3})?`.isFullMatch(id);

# The 18-character form of a Salesforce id. meet-app stores the 18-character ids the add-on
# reads from Salesforce, so a 15-character id given by hand would otherwise match nothing.
# The three extra characters encode, for each block of five, which characters are upper case.
#
# + id - A well-formed id (see isSalesforceId)
# + return - The 18-character id
isolated function toEighteenCharId(string id) returns string {
    if id.length() != 15 {
        return id;
    }
    string suffixAlphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ012345";
    string suffix = "";
    foreach int block in 0 ..< 3 {
        int flags = 0;
        foreach int i in 0 ..< 5 {
            string c = id.substring(block * 5 + i, block * 5 + i + 1);
            if c >= "A" && c <= "Z" {
                flags += 1 << i;
            }
        }
        suffix += suffixAlphabet.substring(flags, flags + 1);
    }
    return id + suffix;
}

# Every Drive file a meeting has: the recording, transcript and smart notes ids on the meeting
# row (pre-V6, still read), and every part's file. Each id appears once: the V6 migration gave
# each row's existing file a part too.
#
# + candidate - The meeting, as the account purge read it
# + return - The Drive file ids, or error if the parts could not be read
isolated function accountMeetingFileIds(database:AccountPurgeCandidate candidate) returns string[]|error {
    string[] fileIds = [];
    foreach string? fileId in [candidate.recordingFileId, candidate.transcriptFileId, candidate.smartNotesFileId] {
        addUnique(fileIds, fileId);
    }
    database:PartKind[] kinds = [database:RECORDING_PART, database:TRANSCRIPT_PART, database:SMART_NOTE_PART];
    foreach database:PartKind kind in kinds {
        database:MeetingPart[] parts = check database:getMeetingParts(kind, candidate.meetingId);
        foreach database:MeetingPart part in parts {
            addUnique(fileIds, part.driveFileId);
        }
    }
    return fileIds;
}

# Adds a value to a list unless it is blank or already there.
#
# + values - The list
# + value - The value, if any
isolated function addUnique(string[] values, string? value) {
    if value is string && value.trim() != "" && values.indexOf(value) == () {
        values.push(value);
    }
}

# Deletes a meeting's Drive files. A file Drive no longer has counts as deleted, so a purge
# that failed part-way can simply run again.
#
# + meetingId - The meeting, for the log
# + fileIds - Its Drive file ids
# + return - [files Drive no longer had, whether every file is now gone]
isolated function deleteMeetingFiles(int meetingId, string[] fileIds) returns [int, boolean] {
    int alreadyGone = 0;
    boolean allDeleted = true;
    foreach string fileId in fileIds {
        boolean|error deleted = driveservice:deleteFile(fileId);
        if deleted is error {
            log:printError(string `Account purge: could not delete Drive file ${fileId} of meeting ${meetingId}.`,
                    deleted);
            allDeleted = false;
            continue;
        }
        if !deleted {
            alreadyGone += 1;
        }
    }
    return [alreadyGone, allDeleted];
}

# Runs one batch of the account purge: for each of the Account's ended meetings after the
# cursor, deletes its Drive files, has echo-backend erase its analysis and the Account's deal
# data, then deletes its rows. A step that fails stops that meeting there, so nothing a retry
# needs is lost; every step is safe to repeat.
#
# + accountId - Salesforce Account Id, in its 18-character form
# + requestedOpportunityIds - The Account's Opportunity ids the caller knows, 18-character form
# + dryRun - When true, only report what would be deleted
# + 'limit - Most meetings in the batch
# + afterMeetingId - Cursor from the previous batch
# + caller - Who asked, for the log (`client:<id>` or an admin's email)
# + return - What was done, or error when the meetings could not be read at all
isolated function runAccountPurge(string accountId, string[] requestedOpportunityIds, boolean dryRun, int 'limit,
        int afterMeetingId, string caller) returns AccountPurgeResponse|error {
    // One cutoff for the whole batch, so a meeting that ends while it runs is either purged or
    // counted as not ended, never neither.
    string cutoff = check database:fetchUtcNow();
    database:AccountPurgeCandidate[] candidates =
        check database:fetchAccountPurgeCandidates(accountId, cutoff, afterMeetingId, 'limit);
    string[] opportunityIds = [];
    foreach string opportunityId in [...requestedOpportunityIds, ...check database:fetchAccountPendingLinkOpportunities(accountId)] {
        addUnique(opportunityIds, opportunityId);
    }
    boolean lastBatch = candidates.length() < 'limit;
    int? nextAfterMeetingId = lastBatch ? () : candidates[candidates.length() - 1].meetingId;

    AccountPurgeItem[] items = [];
    // The meetings whose files are all gone, which go on to echo-backend and the database.
    AccountPurgeItem[] filesDeleted = [];
    // The files deleted per meeting, which the row delete checks are still all it has.
    map<string[]> deletedFiles = {};
    foreach database:AccountPurgeCandidate candidate in candidates {
        string[]|error fileIds = accountMeetingFileIds(candidate);
        if fileIds is error {
            log:printError(string `Account purge: could not read the files of meeting ${candidate.meetingId}.`,
                    fileIds);
            items.push({
                meetingId: candidate.meetingId,
                startTime: candidate.startTime,
                files: 0,
                filesAlreadyGone: 0,
                status: DRIVE_DELETE_FAILED
            });
            continue;
        }
        AccountPurgeItem item = {
            meetingId: candidate.meetingId,
            startTime: candidate.startTime,
            files: fileIds.length(),
            filesAlreadyGone: 0,
            status: WOULD_PURGE
        };
        items.push(item);
        addUnique(opportunityIds, candidate.opportunityId);
        if dryRun {
            continue;
        }
        [int, boolean] [alreadyGone, allDeleted] = deleteMeetingFiles(candidate.meetingId, fileIds);
        item.filesAlreadyGone = alreadyGone;
        if !allDeleted {
            item.status = DRIVE_DELETE_FAILED;
            continue;
        }
        filesDeleted.push(item);
        deletedFiles[candidate.meetingId.toString()] = fileIds;
    }

    if dryRun {
        log:printInfo(string `Account purge dry run by ${caller}: ${items.length()} meeting(s).`);
        return {
            accountId,
            dryRun,
            complete: true,
            meetings: items,
            echoOpportunityIds: [],
            pendingLinksDeleted: (),
            upcomingMeetings: lastBatch ? countUpcoming(accountId, cutoff) : (),
            nextAfterMeetingId
        };
    }

    // Called on every batch, even one with no meetings left: echo-backend also erases the
    // Opportunities it has recorded under the account, which meet-app may never have seen.
    int[] purgeMeetingIds = from AccountPurgeItem item in filesDeleted
        select item.meetingId;
    echobackend:AccountPurgeResult|error echoResult =
        echobackend:purgeAccount(accountId, purgeMeetingIds, opportunityIds);
    string[] echoOpportunityIds = [];
    if echoResult is error {
        log:printError(string `Account purge: echo-backend could not erase the analysis of ` +
                string `${purgeMeetingIds.length()} meeting(s).`, echoResult);
        foreach AccountPurgeItem item in filesDeleted {
            item.status = ECHO_PURGE_FAILED;
        }
    } else {
        echoOpportunityIds = echoResult.opportunityIds;
        int[] deletedMeetingIds = [];
        foreach AccountPurgeItem item in filesDeleted {
            boolean|database:NewFilesArrived|error deleted = database:deleteAccountMeeting(item.meetingId,
                    accountId, deletedFiles[item.meetingId.toString()] ?: []);
            if deleted is database:NewFilesArrived {
                log:printWarn(string `Account purge: kept meeting ${item.meetingId} for a retry.`, deleted);
                item.status = NEW_FILES_ARRIVED;
                continue;
            }
            if deleted is error {
                log:printError(string `Account purge: could not delete meeting ${item.meetingId}.`, deleted);
                item.status = DB_DELETE_FAILED;
                continue;
            }
            item.status = PURGED;
            deletedMeetingIds.push(item.meetingId);
        }
        // echo-backend's poll reads the meeting rows, so it could have queued a new run for a
        // meeting between the purge above and the delete. Its transcript is gone from Drive,
        // so such a run holds no content, but erase it too. Safe to repeat.
        if deletedMeetingIds.length() > 0 {
            echobackend:AccountPurgeResult|error sweep =
                echobackend:purgeAccount(accountId, deletedMeetingIds, opportunityIds);
            if sweep is error {
                log:printWarn(string `Account purge: the follow-up echo-backend purge of ` +
                        string `${deletedMeetingIds.length()} meeting(s) failed; only an analysis run ` +
                        "started in between, which has no transcript to read, could be left.", sweep);
            }
        }
    }

    boolean complete = echoResult !is error && items.every(item => item.status == PURGED);
    int? pendingLinksDeleted = ();
    // The link choices hold Opportunity ids echo-backend needs, so they go only once it has
    // erased those.
    if lastBatch && echoResult !is error {
        int|error deletedLinks = database:deleteAccountPendingLinks(accountId);
        if deletedLinks is error {
            log:printError("Account purge: could not delete the account's pending meeting links.", deletedLinks);
            complete = false;
        } else {
            pendingLinksDeleted = deletedLinks;
        }
    }

    int purged = items.filter(item => item.status == PURGED).length();
    log:printInfo(string `Account purge by ${caller}: ${purged} of ${items.length()} meeting(s) purged, ` +
            string `${echoOpportunityIds.length()} opportunity(ies) erased in echo-backend, complete=${complete}.`);
    return {
        accountId,
        dryRun,
        complete,
        meetings: items,
        echoOpportunityIds,
        pendingLinksDeleted,
        upcomingMeetings: lastBatch ? countUpcoming(accountId, cutoff) : (),
        nextAfterMeetingId
    };
}

# The Account's meetings that had not ended at the batch's cutoff, for the report; () if they
# could not be counted.
#
# + accountId - Salesforce Account Id
# + cutoff - The cutoff the batch selected meetings with
# + return - The count, or () on error (logged)
isolated function countUpcoming(string accountId, string cutoff) returns int? {
    int|error upcoming = database:countAccountUpcomingMeetings(accountId, cutoff);
    if upcoming is error {
        log:printError("Account purge: could not count the account's upcoming meetings.", upcoming);
        return ();
    }
    return upcoming;
}
