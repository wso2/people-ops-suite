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

# client retry configuration for max retry attempts. Kept at one: the Meet-artifact pipeline is
# already retried as a whole by Pub/Sub, and each retry here holds a CES connection open
# while the service is struggling.
public const int RETRY_COUNT = 1;

# Seconds a CES call may take before it is abandoned. Healthy calls take under ten; a call
# still running at thirty is almost always one CES has stopped answering, and holding it for
# the gateway's full sixty only keeps an overloaded CES busier.
const decimal REQUEST_TIMEOUT_SECONDS = 30;

# client retry configuration for wait interval in seconds.
public const decimal RETRY_INTERVAL = 3.0;

# client retry configuration for interval increment in seconds.
public const float RETRY_BACKOFF_FACTOR = 2.0;

# client retry configuration for maximum wait interval in seconds.
public const decimal RETRY_MAX_INTERVAL = 20.0;

# Conference solution type used for Google Meet integration.
const string CONFERENCE_SOLUTION_TYPE = "hangoutsMeet";
