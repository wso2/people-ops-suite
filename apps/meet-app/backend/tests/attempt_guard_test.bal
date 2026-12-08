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
import ballerina/test;
import ballerina/time;

const string TRANSCRIPT = "conferenceRecords/abc/transcripts/t1";
const string SMART_NOTES = "conferenceRecords/abc/smartNotes/s1";

@test:Config
function testOnlyOneDeliveryWinsWhileARunIsInProgress() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    // Redeliveries while the first run is still going.
    test:assertFalse(claimAttempt(TRANSCRIPT, 1000));
    test:assertFalse(claimAttempt(TRANSCRIPT, 1010));
}

@test:Config
function testAFailedArtifactPausesBeforeItsNextRun() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    attemptFailed(TRANSCRIPT, 1060);
    // The pause counts from the failure, not from the start of the run.
    test:assertFalse(claimAttempt(TRANSCRIPT, 1170));
    test:assertTrue(claimAttempt(TRANSCRIPT, 1060 + ATTEMPT_PAUSE_SECONDS));
}

@test:Config
function testARunThatNeverReportsBackStopsBlockingAfterThePause() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    // No attemptFailed or attemptFinished: the run crashed or returned early.
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000 + ATTEMPT_PAUSE_SECONDS));
}

@test:Config
function testAFinishedArtifactCanRunAgainAtOnce() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    attemptFinished(TRANSCRIPT);
    test:assertTrue(claimAttempt(TRANSCRIPT, 1001));
}

@test:Config
function testArtifactsArePacedSeparately() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    // The smart notes may be the same Drive document, but they are their own artifact.
    test:assertTrue(claimAttempt(SMART_NOTES, 1000));
}

@test:Config
function testEntriesOlderThanTheGiveUpAgeAreDropped() {
    resetAttempts();
    test:assertTrue(claimAttempt(TRANSCRIPT, 1000));
    test:assertTrue(claimAttempt(SMART_NOTES, 1000 + GIVE_UP_AFTER_SECONDS + 1));
    lock {
        test:assertEquals(lastAttempt.keys(), [SMART_NOTES]);
    }
}

@test:Config
function testANotificationIsGivenUpOnOnlyAfterADay() returns error? {
    time:Utc now = check time:utcFromString("2026-12-08T12:00:00Z");
    test:assertFalse(shouldGiveUp("2026-12-07T12:30:00.123456789Z", now));
    test:assertTrue(shouldGiveUp("2026-12-07T11:30:00.123456789Z", now));
}

@test:Config
function testAMissingOrUnreadablePublishTimeIsNeverGivenUpOn() returns error? {
    time:Utc now = check time:utcFromString("2026-12-08T12:00:00Z");
    test:assertFalse(shouldGiveUp((), now));
    test:assertFalse(shouldGiveUp("yesterday", now));
}
