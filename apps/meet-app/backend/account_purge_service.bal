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
import meet_app.echobackend;

import ballerina/http;
import ballerina/log;

configurable int accountPurgeListenerPort = 9096;

// OAuth2 client ids of the services allowed to run the account purge (the integration that
// reacts to an Account deleted in Salesforce). Empty admits Sales admins only.
configurable string[] & readonly accountPurgeAllowedClients = [];

// Internal listener for erasing a deleted Salesforce Account's meeting data, deliberately
// separate from the main service on 9090: that is the API the web app calls, admits USER
// tokens only, and must not offer a destructive route. This one is published as its own
// Choreo endpoint, visible inside the organization only, with gateway security ON: the
// gateway authenticates the caller and passes its backend JWT in `x-jwt-assertion`, which
// `authorizeAdminOrService` checks. A calling service's Choreo app must subscribe to it.
//
// Base path `/`: Choreo uses the service path as the endpoint's context, and on Stage only
// endpoints with context `/` have deployed.
service / on new http:Listener(accountPurgeListenerPort) {

    # Erase everything kept about a customer's meetings once their Account is deleted in
    # Salesforce. For an allowed service (`accountPurgeAllowedClients`) or a Sales admin.
    #
    # For every meeting linked to the Account that has ended, in this order: its recordings,
    # transcripts and smart notes are deleted from Drive (permanently); echo-backend erases its
    # MEDDPICC analysis and transcript copy, plus the Account's deal data; the meeting's rows
    # are deleted here. Salesforce is not touched. Meetings that have not ended are left in
    # place and counted in `upcomingMeetings`.
    #
    # Works in batches, to keep each call short of the gateway's 60-second cap: repeat with
    # `afterMeetingId = nextAfterMeetingId` until it is absent. 200 means every step of the
    # batch succeeded; 502 (same body) means some did not, and repeating the same call retries
    # them. See docs/account-purge-api.md.
    #
    # + assertion - Choreo's backend JWT for the caller
    # + id - Salesforce Account Id, 15 or 18 characters
    # + dryRun - Required: true to only report what would be deleted, false to delete
    # + 'limit - Most meetings per batch (1-10)
    # + afterMeetingId - Cursor from the previous batch
    # + request - Optional body: the Account's Opportunity ids, as the caller knew them
    # + return - The batch's result; 400, 401, 403, 500, 502 or 503 otherwise
    resource function post accounts/[string id]/purge(
            @http:Header {name: "x-jwt-assertion"} string? assertion,
            boolean? dryRun = (), int 'limit = 5, int afterMeetingId = 0,
            @http:Payload AccountPurgeRequest? request = ())
            returns AccountPurgeResponse|http:BadGateway|http:BadRequest|http:Unauthorized|http:Forbidden|
                http:InternalServerError|http:ServiceUnavailable {

        string|authorization:CallerUnauthenticated|authorization:CallerForbidden caller =
            authorization:authorizeAdminOrService(assertion, accountPurgeAllowedClients);
        if caller is authorization:CallerUnauthenticated {
            log:printError("Refused an account purge call.", caller);
            return <http:Unauthorized>{body: {message: "Unauthorized."}};
        }
        if caller is authorization:CallerForbidden {
            log:printError("Refused an account purge call.", caller);
            return <http:Forbidden>{body: {message: "Only an allowed service or a Sales admin can purge an account."}};
        }
        if dryRun is () {
            return <http:BadRequest>{
                body: {message: "dryRun is required: true to only report, false to delete."}
            };
        }
        if !isSalesforceId(id) {
            return <http:BadRequest>{body: {message: "accountId must be a 15 or 18 character Salesforce id."}};
        }
        if 'limit < 1 || 'limit > 10 || afterMeetingId < 0 {
            return <http:BadRequest>{body: {message: "limit must be 1-10 and afterMeetingId >= 0."}};
        }
        string[] opportunityIds = [];
        foreach string opportunityId in request?.opportunityIds ?: [] {
            if !isSalesforceId(opportunityId) {
                return <http:BadRequest>{
                    body: {message: "opportunityIds must be 15 or 18 character Salesforce ids."}
                };
            }
            addUnique(opportunityIds, toEighteenCharId(opportunityId));
        }
        if opportunityIds.length() > 500 {
            return <http:BadRequest>{body: {message: "At most 500 opportunityIds."}};
        }
        // Without echo-backend the MEDDPICC data would be left behind while the meeting ids that
        // reach it are deleted here, so refuse up front rather than purge half.
        if !dryRun && !echobackend:isConfigured() {
            return <http:ServiceUnavailable>{
                body: {message: "echo-backend is not configured, so its MEDDPICC data cannot be erased."}
            };
        }

        AccountPurgeResponse|error result = runAccountPurge(toEighteenCharId(id), opportunityIds, dryRun,
                'limit, afterMeetingId, caller);
        if result is error {
            string customError = "Error occurred while reading the account's meetings to purge!";
            log:printError(customError, result);
            return <http:InternalServerError>{body: {message: customError}};
        }
        if !result.complete {
            return <http:BadGateway>{body: result};
        }
        return result;
    }
}
