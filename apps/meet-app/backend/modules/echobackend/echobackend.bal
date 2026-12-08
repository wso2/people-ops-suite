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
import ballerina/http;
import ballerina/log;

# Base URL of echo-backend's API endpoint, including the version path (for example
# https://<host>/<org>/echo-backend-api/v1.0). Empty switches the notification off, which is the
# safe default: echo-backend then finds new transcripts on its own poll, a few minutes later.
configurable string echoBackendBaseUrl = "";

# OAuth2 client-credentials settings (an Asgardeo client). The token is sent as the bearer token;
# the Choreo gateway validates it and passes it to echo-backend, which accepts it only when this
# client's ID is in its ECHO_WEBHOOK_CLIENT_IDS. Unset switches the notification off.
configurable EchoOauth2Config? echoOauthConfig = ();

# OAuth2 client-credentials settings for echo-backend.
#
# + tokenUrl - Token endpoint
# + clientId - Client ID
# + clientSecret - Client secret
public type EchoOauth2Config record {|
    string tokenUrl;
    string clientId;
    string clientSecret;
|};

# echo-backend gets a notification only when it is fully configured. The OAuth2 client fetches
# its first token while it is created, so a token endpoint that is down at startup only switches
# the notification off (logged) instead of stopping meet-app; echo-backend's poll still runs.
final http:Client? echoClient = startEchoClient(echoBackendBaseUrl, echoOauthConfig);

isolated function startEchoClient(string baseUrl, EchoOauth2Config? oauth) returns http:Client? {
    http:Client?|error echo = trap newEchoClient(baseUrl, oauth);
    if echo is error {
        log:printWarn("Could not set up the echo-backend client; transcript-ready notifications are off " +
                "and echo-backend will pick transcripts up on its poll.", echo);
        return ();
    }
    return echo;
}

isolated function newEchoClient(string baseUrl, EchoOauth2Config? oauth) returns http:Client?|error {
    if baseUrl.trim() == "" || oauth is () {
        return ();
    }
    // Short timeout and no retries: this runs in the background after the transcript is
    // already stored, and echo-backend's own poll catches anything this call misses.
    http:ClientConfiguration config = {
        httpVersion: http:HTTP_1_1,
        http1Settings: {keepAlive: http:KEEPALIVE_NEVER},
        timeout: 10
    };
    config.auth = {...oauth};
    return new (baseUrl, config);
}

# Tells echo-backend that a meeting's transcript is now ATTACHED, so it starts extracting the
# MEDDPICC answers immediately instead of at its next poll.
#
# Best effort and fire-and-forget: it never returns an error and never throws. A failure here
# must not disturb meet-app's own work, and costs nothing but a short delay, because
# echo-backend polls for attached transcripts as well and picks the meeting up there. It does
# nothing when echo-backend is not configured. Calling it again for the same meeting is
# harmless: echo-backend ignores a meeting it has already analysed or queued.
#
# + meetingId - The meeting's id (the `meeting_id` echo-backend reads)
public isolated function notifyTranscriptReady(int meetingId) {
    http:Client? echo = echoClient;
    if echo is () {
        return;
    }
    error? result = send(echo, meetingId);
    if result is error {
        log:printWarn(string `Could not notify echo-backend about the transcript of meeting ${meetingId}; ` +
                "it will pick the meeting up on its next poll.", result);
    }
}

isolated function send(http:Client echo, int meetingId) returns error? {
    http:Response response = check echo->post(transcriptReadyPath(meetingId), ());
    // 202 is echo-backend's answer whether or not it queued a run (it may already have one).
    if response.statusCode != http:STATUS_ACCEPTED {
        return error(string `echo-backend answered ${response.statusCode}`);
    }
}

isolated function transcriptReadyPath(int meetingId) returns string {
    return string `/internal/meetings/${meetingId}/transcript-ready`;
}

# What echo-backend erased for a deleted Salesforce Account.
#
# + accountId - Salesforce Account Id
# + meetingIds - The meetings whose analysis was erased
# + opportunityIds - Every Opportunity whose MEDDPICC data was erased: the ones sent, and any
# other echo-backend knows to belong to the account
public type AccountPurgeResult record {
    string accountId;
    int[] meetingIds;
    string[] opportunityIds;
};

# Erases everything echo-backend holds for a deleted Salesforce Account: the MEDDPICC analysis
# and transcript copies of the given meetings, and the proposals, approvals, snapshots and
# history of the given Opportunities and of any other Opportunity echo-backend has recorded
# under the account. Calling it again with the same input is harmless.
#
# Unlike notifyTranscriptReady this is not best effort: the caller must know whether it worked,
# so it returns an error when echo-backend is not configured or does not answer 200.
#
# + accountId - Salesforce Account Id
# + meetingIds - The account's meetings (the `meeting_id` echo-backend reads)
# + opportunityIds - The account's Opportunity ids that meet-app knows
# + return - What was erased, or error
public isolated function purgeAccount(string accountId, int[] meetingIds, string[] opportunityIds)
        returns AccountPurgeResult|error {
    http:Client? echo = echoClient;
    if echo is () {
        return error("echo-backend is not configured (echoBackendBaseUrl / echoOauthConfig)");
    }
    return sendPurge(echo, accountId, meetingIds, opportunityIds);
}

isolated function sendPurge(http:Client echo, string accountId, int[] meetingIds, string[] opportunityIds)
        returns AccountPurgeResult|error {
    http:Response response = check echo->post(accountPurgePath(accountId), {meetingIds, opportunityIds});
    if response.statusCode != http:STATUS_OK {
        return error(string `echo-backend answered ${response.statusCode}`);
    }
    json payload = check response.getJsonPayload();
    return payload.cloneWithType();
}

# Whether echo-backend is configured, so that purgeAccount can reach it.
#
# + return - true when it is configured
public isolated function isConfigured() returns boolean => echoClient !is ();

isolated function accountPurgePath(string accountId) returns string {
    return string `/internal/accounts/${accountId}/purge`;
}
