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
import ballerina/jwt;
import ballerina/test;

final readonly & string[] allowed = ["purge-client"];

@test:Config
function testAllowedServiceIsAdmittedByAzp() {
    jwt:Payload payload = {"azp": "purge-client"};
    test:assertEquals(adminOrServiceCaller(payload, allowed), "client:purge-client");
}

@test:Config
function testAllowedServiceIsAdmittedByClientId() {
    jwt:Payload payload = {"client_id": "purge-client"};
    test:assertEquals(adminOrServiceCaller(payload, allowed), "client:purge-client");
}

@test:Config
function testOtherServiceIsForbidden() {
    jwt:Payload payload = {"azp": "someone-else"};
    test:assertTrue(adminOrServiceCaller(payload, allowed) is CallerForbidden);
}

@test:Config
function testSalesAdminIsAdmitted() {
    jwt:Payload payload = {"azp": "meet-app-webapp", "email": "admin@wso2.com", "groups": ["test-sales-admin"]};
    test:assertEquals(adminOrServiceCaller(payload, allowed), "admin@wso2.com");
}

// Q13: the Sales team can use the app but must not run a purge.
@test:Config
function testSalesTeamMemberIsForbidden() {
    jwt:Payload payload = {"azp": "meet-app-webapp", "email": "am@wso2.com", "groups": ["test-sales-team"]};
    test:assertTrue(adminOrServiceCaller(payload, allowed) is CallerForbidden);
}

// Q17: with no service configured, admins still get in and services do not.
@test:Config
function testEmptyAllowlistAdmitsAdminsOnly() {
    jwt:Payload serviceToken = {"azp": "purge-client"};
    jwt:Payload admin = {"email": "admin@wso2.com", "groups": ["test-sales-admin"]};
    test:assertTrue(adminOrServiceCaller(serviceToken, []) is CallerForbidden);
    test:assertEquals(adminOrServiceCaller(admin, []), "admin@wso2.com");
}

@test:Config
function testMissingOrBrokenTokenIsUnauthenticated() {
    test:assertTrue(authorizeAdminOrService((), allowed) is CallerUnauthenticated);
    test:assertTrue(authorizeAdminOrService(" ", allowed) is CallerUnauthenticated);
    test:assertTrue(authorizeAdminOrService("not-a-jwt", allowed) is CallerUnauthenticated);
}
