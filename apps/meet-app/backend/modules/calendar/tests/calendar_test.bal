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
function testBothOwnDomainsAreInternal() {
    test:assertTrue(isInternalEmail("am@wso2.com"));
    test:assertTrue(isInternalEmail("se@choreolabs.com"));
    test:assertTrue(isInternalEmail("First.Last@ChoreoLabs.com"), "case does not matter");
}

@test:Config
function testOtherDomainsAreNotInternal() {
    test:assertFalse(isInternalEmail("buyer@customer.example.com"));
    test:assertFalse(isInternalEmail("am@wso2.com.example.net"), "a domain that only starts with ours");
    test:assertFalse(isInternalEmail("am@notchoreolabs.com"), "a domain that only ends with ours");
    test:assertFalse(isInternalEmail("choreolabs.com"), "no address");
}
