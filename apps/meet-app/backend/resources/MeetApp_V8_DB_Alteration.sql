-- MeetApp V8 — find a Salesforce Account's meetings quickly, for the account purge
--
-- Run once against the `people_ops_suite` database, AFTER MeetApp_V7_DB_Alteration.sql.
-- Not idempotent, by the same deliberate choice V3 to V7 made: re-running errors on the
-- existing index, which is the intended guard against running it twice.
--
-- ADDITIVE ONLY. No column changes; two indexes and one new table.
--
-- WHY THIS EXISTS
--
-- When a customer's Account is deleted in Salesforce, POST /accounts/{accountId}/purge erases
-- its meetings: their Drive files, echo-backend's MEDDPICC analysis and the rows themselves.
-- It looks meetings and unmatched link choices up by `account_id`, which had no index.
--
-- `purged_meeting_space` remembers the Meet space of every purged meeting. The Calendar event
-- is left in place, so without it a later change to the event would register the meeting
-- again, and a recording, transcript or smart notes file that arrives after the purge would
-- be left in Drive. Registration skips a space listed here, and the Meet artifact handlers
-- delete a late file of one. It holds Meet's opaque space name only, no customer data.

USE people_ops_suite;

ALTER TABLE meeting
    ADD INDEX idx_meeting_account_id (account_id, meeting_id);

ALTER TABLE pending_meeting_link
    ADD INDEX idx_pending_meeting_link_account_id (account_id);

CREATE TABLE purged_meeting_space (
    space_name VARCHAR(255) NOT NULL PRIMARY KEY,
    purged_on  TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
);
