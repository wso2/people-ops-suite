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
import ballerina/http;

configurable string calendarBaseUrl = ?;
configurable CalendarRetryConfig retryConfig = ?;
configurable Oauth2Config oauthConfig = ?;

# Hr Entity -> HRIS Calendar Event Service Credentials.
@display {
    label: "Google Meet Scheduler Service",
    id: "hris/google-meet-scheduler-service"
}

final http:Client calendarClient = check new (calendarBaseUrl, {
    auth: {
        ...oauthConfig
    },
    httpVersion: http:HTTP_1_1,
    http1Settings: {keepAlive: http:KEEPALIVE_NEVER},
    timeout: REQUEST_TIMEOUT_SECONDS,
    retryConfig: {
        ...retryConfig
    }
});

# Builds the error for a CES response that was not the success status. The body is read as
# text, not JSON: when CES is overloaded the answer comes from the proxy in front of it, as
# plain text ("upstream connect error ... reset reason: overflow"), and parsing that as JSON
# would replace the real status and message with a JSON parse error.
#
# + response - The unsuccessful response
# + return - An error carrying the status code and the body as sent
isolated function responseError(http:Response response) returns error {
    string|error body = response.getTextPayload();
    return error(string `Status: ${response.statusCode}, Response: ${body is string ? body : "<unreadable body>"}`);
}
