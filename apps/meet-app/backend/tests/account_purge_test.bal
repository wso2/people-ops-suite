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

@test:Config
function testSalesforceIdShape() {
    test:assertTrue(isSalesforceId("0015000000Gv7qJ"));
    test:assertTrue(isSalesforceId("0015000000Gv7qJAAR"));
    test:assertFalse(isSalesforceId("0015000000Gv7q"), "14 characters");
    test:assertFalse(isSalesforceId("0015000000Gv7qJA"), "16 characters");
    test:assertFalse(isSalesforceId("0015000000Gv7q%27"), "only letters and digits reach a query");
    test:assertFalse(isSalesforceId(""));
}

// The example Salesforce documents for its 15 to 18 character conversion.
@test:Config
function testFifteenCharIdBecomesEighteen() {
    test:assertEquals(toEighteenCharId("0015000000Gv7qJ"), "0015000000Gv7qJAAR");
    test:assertEquals(toEighteenCharId("0015000000Gv7qJAAR"), "0015000000Gv7qJAAR", "18 is kept as it is");
    test:assertEquals(toEighteenCharId("ABCDEABCDEABCDE"), "ABCDEABCDEABCDE555");
}

@test:Config
function testValuesAreListedOnce() {
    string[] fileIds = [];
    addUnique(fileIds, "f1");
    addUnique(fileIds, ());
    addUnique(fileIds, " ");
    addUnique(fileIds, "f1");
    addUnique(fileIds, "f2");
    test:assertEquals(fileIds, ["f1", "f2"]);
}
