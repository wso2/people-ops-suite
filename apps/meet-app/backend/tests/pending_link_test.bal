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
import meet_app.database;

import ballerina/jwt;
import ballerina/test;

@test:Config
function testMeetingCodeIsReadFromTheUri() {
    test:assertEquals(meetingCodeFromUri("https://meet.google.com/abc-defg-hij"), "abc-defg-hij");
    test:assertEquals(meetingCodeFromUri("https://meet.google.com/ABC-DEFG-HIJ?hs=122"), "abc-defg-hij");
    test:assertEquals(meetingCodeFromUri("https://meet.google.com/lookup/xyz"), ());
}

@test:Config
function testOnlyMeetCodesAreAccepted() {
    test:assertTrue(isMeetingCode("abc-defg-hij"));
    test:assertFalse(isMeetingCode("abc-defg-hi"));
    test:assertFalse(isMeetingCode("abc-defg-hij; DROP"));
    test:assertFalse(isMeetingCode(""));
}

@test:Config
function testRequestBlanksAreStoredAsNull() {
    database:PendingMeetingLink link = toPendingMeetingLink({
        meetingType: "renewal",
        opportunityId: " 006A ",
        opportunityDetails: "{\"stage\":\"Proposal\"}",
        accountId: "",
        description: "   "
    }, "abc-defg-hij");
    test:assertEquals(link.meetingCode, "abc-defg-hij");
    test:assertEquals(link.opportunityId, "006A");
    test:assertEquals(link.opportunityDetails, "{\"stage\":\"Proposal\"}");
    test:assertEquals(link.accountId, ());
    test:assertEquals(link.description, ());
}

@test:Config
function testABrokenDealSnapshotIsDroppedNotTheLink() {
    database:PendingMeetingLink link = toPendingMeetingLink({
        opportunityId: "006A",
        opportunityDetails: "{not json"
    }, "abc-defg-hij");
    test:assertEquals(link.opportunityId, "006A");
    test:assertEquals(link.opportunityDetails, ());
}

@test:Config
function testPendingLinkFillsAnEventWithNoLink() {
    database:PendingMeetingLink pending = {
        meetingCode: "abc-defg-hij",
        meetingType: "renewal",
        opportunityId: "006A",
        opportunityDetails: "{}",
        accountId: "001A",
        accountName: "Acme"
    };
    LinkFields merged = mergeLinkFields({}, pending);
    test:assertEquals(merged, <LinkFields>{
        opportunityId: "006A",
        opportunityDetails: "{}",
        meetingType: "renewal",
        accountId: "001A",
        accountName: "Acme",
        leadId: (),
        leadCompany: ()
    });
}

@test:Config
function testTheEventsOwnLinkWinsOverThePendingOne() {
    database:PendingMeetingLink pending = {meetingCode: "abc-defg-hij", opportunityId: "006OLD"};
    LinkFields fromEvent = {opportunityId: "006NEW", meetingType: "monthly_weekly"};
    test:assertEquals(mergeLinkFields(fromEvent, pending), fromEvent);
}

@test:Config
function testTheEventsCallTypeWinsWhenOnlyThePendingLinkHasATarget() {
    database:PendingMeetingLink pending = {meetingCode: "abc-defg-hij", meetingType: "inbound",
        leadId: "00QA", leadCompany: "Acme"};
    LinkFields merged = mergeLinkFields({meetingType: "internal"}, pending);
    test:assertEquals(merged.meetingType, "internal");
    test:assertEquals(merged.leadId, "00QA");
    test:assertEquals(merged.leadCompany, "Acme");
}

@test:Config
function testNoPendingLinkLeavesTheEventAsItIs() {
    LinkFields fromEvent = {accountId: "001A", accountName: "Acme"};
    test:assertEquals(mergeLinkFields(fromEvent, ()), fromEvent);
}

@test:Config
function testARequestNeedsADealAccountOrLead() {
    test:assertFalse(hasLinkTarget({meetingType: "internal"}));
    test:assertFalse(hasLinkTarget({opportunityId: "  ", accountId: "", leadId: ()}));
    test:assertTrue(hasLinkTarget({opportunityId: "006A"}));
    test:assertTrue(hasLinkTarget({accountId: "001A"}));
    test:assertTrue(hasLinkTarget({leadId: "00QA"}));
}

@test:Config
function testAServiceCallerNeedsABearerToken() {
    readonly & jwt:ValidatorConfig validator =
        authorization:serviceTokenValidator("https://issuer.example", "https://issuer.example/jwks");
    readonly & string[] allowed = ["client-a"];
    test:assertTrue(authorization:authorizeServiceCaller((), validator, allowed) is error);
    test:assertTrue(authorization:authorizeServiceCaller("Basic abc", validator, allowed) is error);
    test:assertTrue(authorization:authorizeServiceCaller("Bearer ", validator, allowed) is error);
    test:assertTrue(authorization:authorizeServiceCaller("Bearer not-a-jwt", validator, allowed) is error);
}

@test:Config
function testTheBearerSchemeIsCaseInsensitive() {
    readonly & jwt:ValidatorConfig validator =
        authorization:serviceTokenValidator("https://issuer.example", "https://issuer.example/jwks");
    readonly & string[] allowed = ["client-a"];
    // A lowercase scheme passes the header check and reaches the empty-token check.
    string|error empty = authorization:authorizeServiceCaller("bearer ", validator, allowed);
    test:assertEquals(empty is error ? empty.message() : "", "Empty bearer token.");
    string|error malformed = authorization:authorizeServiceCaller("Bearerx abc", validator, allowed);
    test:assertEquals(malformed is error ? malformed.message() : "", "Missing or malformed Authorization header.");
}
