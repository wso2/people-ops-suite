-- MeetApp V8 — find a Salesforce Account's meetings quickly, for the account purge
--
-- Run once against the `people_ops_suite` database, AFTER MeetApp_V7_DB_Alteration.sql.
-- Not idempotent, by the same deliberate choice V3 to V7 made: re-running errors on the
-- existing index, which is the intended guard against running it twice.
--
-- ADDITIVE ONLY. No column changes; only two indexes.
--
-- WHY THIS EXISTS
--
-- When a customer's Account is deleted in Salesforce, POST /accounts/{accountId}/purge erases
-- its meetings: their Drive files, echo-backend's MEDDPICC analysis and the rows themselves.
-- It looks meetings and unmatched link choices up by `account_id`, which had no index.

USE people_ops_suite;

ALTER TABLE meeting
    ADD INDEX idx_meeting_account_id (account_id, meeting_id);

ALTER TABLE pending_meeting_link
    ADD INDEX idx_pending_meeting_link_account_id (account_id);
