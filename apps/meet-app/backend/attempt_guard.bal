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
import ballerina/time;

// Paces the Meet-artifact pipeline when its notifications keep failing.
//
// Pub/Sub redelivers a notification whenever the push is not answered with a 2xx within its
// ack deadline -- including while the first delivery is still being processed -- and it
// retries without a backoff of its own. When CES slowed down on 2026-12-07 that turned two
// notifications into several parallel attaches every few seconds for six hours, which kept
// CES overloaded for everyone. The subscription's settings are not ours to change, so the
// pacing lives here:
//
// - One run at a time per artifact, and at most one run every ATTEMPT_PAUSE_SECONDS. Any
//   delivery that arrives sooner is turned away (the webhook answers 503 and Pub/Sub tries
//   again later) without touching CES or drive-service.
// - A notification older than GIVE_UP_AFTER_SECONDS whose run still fails is acknowledged, so
//   Pub/Sub stops sending it. Its file stays in Drive; it is just not on the event.
//
// The record is in memory, per replica. A restart forgets it and several replicas each keep
// their own, so both can only add an attempt, never lose one -- the safe direction for a
// pipeline whose output is otherwise not retried by anything.

# Seconds between two runs for the same artifact. Also how long a run counts as "in
# progress": a run that never reports back (a crash, an early return) stops blocking its
# artifact after this long instead of forever. Longer than a single CES call can take even
# with the client's retry count left at three: four 30s timeouts plus the 3 + 6 + 12s waits
# between them is about 141s.
const decimal ATTEMPT_PAUSE_SECONDS = 180;

# Age of a notification after which a failing run is given up on, in seconds.
const decimal GIVE_UP_AFTER_SECONDS = 86400;

# One run's hold on an artifact: when it started (or, after a failure, when it failed), as
# monotonic seconds, and the ticket that identifies the run.
type Claim readonly & record {|
    decimal at;
    int ticket;
|};

# The latest claim on each artifact, by its Meet resource name, and the next ticket to hand
# out. An artifact is in here only while it has a run in progress or a failure it is pausing
# after; a success or a give-up removes it.
isolated record {|
    map<Claim> claims;
    int nextTicket;
|} attempts = {claims: {}, nextTicket: 1};

# Claims a run for an artifact. The check and the claim are one step under the lock, so two
# deliveries arriving together cannot both win.
#
# + name - The artifact's Meet resource name
# + now - The current monotonic time, in seconds
# + return - The run's ticket when it may run now, to hand back to attemptFailed or
#   attemptFinished; `()` when the artifact ran or failed less than ATTEMPT_PAUSE_SECONDS ago
#   (or is running)
isolated function claimAttempt(string name, decimal now) returns int? {
    lock {
        // Entries whose notifications stopped arriving would otherwise stay forever.
        foreach [string, Claim] [key, claim] in attempts.claims.entries() {
            if now - claim.at > GIVE_UP_AFTER_SECONDS {
                _ = attempts.claims.remove(key);
            }
        }
        Claim? previous = attempts.claims[name];
        if previous is Claim && now - previous.at < ATTEMPT_PAUSE_SECONDS {
            return ();
        }
        int ticket = attempts.nextTicket;
        attempts.nextTicket += 1;
        attempts.claims[name] = {at: now, ticket};
        return ticket;
    }
}

# Records that a run failed, so the pause is counted from the end of the run rather than its
# start. Does nothing when a later run has taken the artifact over: a run that outlived its
# claim must not reset the newer run's.
#
# + name - The artifact's Meet resource name
# + ticket - The ticket claimAttempt gave this run
# + now - The current monotonic time, in seconds
isolated function attemptFailed(string name, int ticket, decimal now) {
    lock {
        Claim? current = attempts.claims[name];
        if current is Claim && current.ticket == ticket {
            attempts.claims[name] = {at: now, ticket};
        }
    }
}

# Forgets an artifact once it needs no more runs: it succeeded, or was given up on. Does
# nothing when a later run has taken the artifact over: a run that outlived its claim must
# not release the newer run's.
#
# + name - The artifact's Meet resource name
# + ticket - The ticket claimAttempt gave this run
isolated function attemptFinished(string name, int ticket) {
    lock {
        Claim? current = attempts.claims[name];
        if current is Claim && current.ticket == ticket {
            _ = attempts.claims.remove(name);
        }
    }
}

# Forgets every artifact. For tests only.
isolated function resetAttempts() {
    lock {
        attempts.claims.removeAll();
    }
}

# Whether a failing notification is old enough to give up on. A missing or unreadable publish
# time is never given up on: the notification keeps being retried until Pub/Sub itself drops
# it.
#
# + publishTime - When Pub/Sub published the notification (RFC 3339), if it said
# + now - The current time
# + return - Whether to acknowledge the notification instead of retrying it
isolated function shouldGiveUp(string? publishTime, time:Utc now) returns boolean {
    if publishTime is () {
        return false;
    }
    time:Utc|error published = time:utcFromString(publishTime);
    if published is error {
        return false;
    }
    return time:utcDiffSeconds(now, published) > GIVE_UP_AFTER_SECONDS;
}
