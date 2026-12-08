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
import ballerina/http;
import ballerina/test;

// A stand-in for drive-service's space listing that records what meet-app asked for.
isolated string lastArtifactsQuery = "";

listener http:Listener mockDriveService = new (19098);

service / on mockDriveService {
    // Delete: "gone" is a file Drive no longer has, "locked" one the Shared Account cannot delete.
    resource function delete files/[string fileId]() returns http:NoContent|http:NotFound|http:BadGateway {
        if fileId == "gone" {
            return <http:NotFound>{body: {message: "file not found in Drive"}};
        }
        if fileId == "locked" {
            return <http:BadGateway>{body: {message: "failed to delete Drive file"}};
        }
        return http:NO_CONTENT;
    }

    resource function get spaces/[string spaceId]/artifacts(string 'from, string to) returns json {
        lock {
            lastArtifactsQuery = string `${spaceId} ${'from} ${to}`;
        }
        return {
            calls: [
                {
                    conferenceRecordName: "conferenceRecords/c1",
                    startTime: "2026-10-01T10:00:00Z",
                    endTime: "2026-10-01T11:00:00Z",
                    recordings: [
                        {name: "conferenceRecords/c1/recordings/r1", fileId: "f1", startTime: "", endTime: ""},
                        {name: "conferenceRecords/c1/recordings/r2", fileId: "f2", startTime: "", endTime: ""}
                    ],
                    transcripts: [],
                    smartNotes: []
                }
            ]
        };
    }
}

@test:Config
function testListSpaceArtifactsAsksForTheSpaceAndWindow() returns error? {
    CallArtifacts[] calls = check listSpaceArtifacts("spaces/abc", "2026-10-01T09:30:00Z", "2026-10-01T11:00:00Z");
    lock {
        test:assertEquals(lastArtifactsQuery, "abc 2026-10-01T09:30:00Z 2026-10-01T11:00:00Z");
    }
    test:assertEquals(calls.length(), 1);
    test:assertEquals(calls[0].recordings.length(), 2);
    test:assertEquals(calls[0].recordings[1].fileId, "f2");
}

@test:Config
function testListSpaceArtifactsRefusesANonSpaceName() {
    CallArtifacts[]|error calls = listSpaceArtifacts("abc-defg-hij", "2026-10-01T09:30:00Z", "2026-10-01T11:00:00Z");
    test:assertTrue(calls is error);
}

// meet-app must read drive-service's resolve response both before and after drive-service
// starts sending the part's call and times, so either can be deployed first.

@test:Config
function testResolveResponseWithoutPartFields() returns error? {
    json older = {spaceName: "spaces/s1", fileId: "f1"};
    RecordingInfoResponse info = check older.cloneWithType();
    test:assertEquals(info.fileId, "f1");
    test:assertEquals(info?.startTime, ());
}

@test:Config
function testResolveResponseWithPartFields() returns error? {
    json newer = {
        spaceName: "spaces/s1",
        fileId: "f2",
        conferenceRecordName: "conferenceRecords/c1",
        startTime: "2026-10-01T10:20:00.123Z",
        endTime: "2026-10-01T10:45:00Z"
    };
    TranscriptInfoResponse info = check newer.cloneWithType();
    test:assertEquals(info?.conferenceRecordName, "conferenceRecords/c1");
    test:assertEquals(info?.startTime, "2026-10-01T10:20:00.123Z");
}

// Why the fields are declared at all: the record is closed, so an undeclared field is refused.
@test:Config
function testResolveResponseRefusesUndeclaredField() {
    json unexpected = {spaceName: "spaces/s1", fileId: "f1", somethingNew: "x"};
    SmartNotesInfoResponse|error info = unexpected.cloneWithType();
    test:assertTrue(info is error);
}

@test:Config
function testDeleteFileReportsDeleted() returns error? {
    test:assertTrue(check deleteFile("f1"));
}

// A file Drive no longer has is not a failure: a purge that stopped part-way must be able to
// run again over the files it already deleted.
@test:Config
function testDeleteFileTreatsNotFoundAsAlreadyGone() returns error? {
    test:assertFalse(check deleteFile("gone"));
}

@test:Config
function testDeleteFileReportsAFailedDelete() {
    boolean|error deleted = deleteFile("locked");
    test:assertTrue(deleted is error, "a file that is still there must not be reported deleted");
    if deleted is error {
        test:assertTrue(deleted.message().includes("502"));
    }
}
