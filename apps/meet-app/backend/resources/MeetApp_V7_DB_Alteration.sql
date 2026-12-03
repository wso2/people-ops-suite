-- MeetApp V7 — the AM's link choice, saved before the event is saved
--
-- Run once against the `people_ops_suite` database, AFTER MeetApp_V6_DB_Alteration.sql.
-- Not idempotent, by the same deliberate choice V3 to V6 made: re-running errors on the
-- existing table, which is the intended guard against running it twice.
--
-- ADDITIVE ONLY. `meeting` is not altered: it already has every column this feeds.
--
-- WHY THIS EXISTS
--
-- The Echo add-on lets an AM pick a deal, account or lead while the event is still a draft,
-- but a Calendar add-on cannot write the event's description or extended properties before
-- the save. Until now the choice was written only after the save, when the AM reopened the
-- event, so a meeting saved without a reopen was registered with no deal.
--
-- Now the add-on's Link click calls POST /meetings/pending: meet-app creates the armed Meet
-- space and saves the choice here, keyed by the space's meeting code. When the event is
-- saved, the calendar watch reads the code from the event, copies the choice onto the
-- `meeting` row and deletes this row. Rows never matched (the draft was discarded) are
-- deleted after 30 days.

USE people_ops_suite;

CREATE TABLE pending_meeting_link (
    -- The Meet code from the link, e.g. `abc-defg-hij`. The draft has no event id yet.
    meeting_code        VARCHAR(32)  NOT NULL PRIMARY KEY,
    -- The same values the watch otherwise reads from the event's private extended
    -- properties, under the `meeting` column names they are copied into.
    meeting_type        VARCHAR(255) NULL,
    opportunity_id      VARCHAR(255) NULL,
    opportunity_details JSON         NULL,
    account_id          VARCHAR(255) NULL,
    account_name        VARCHAR(255) NULL,
    lead_id             VARCHAR(255) NULL,
    lead_company        VARCHAR(255) NULL,
    -- The description the AM typed on the add-on's review card. It is also on the event,
    -- in the link's conference notes; kept here only until the meeting is registered.
    description         TEXT         NULL,
    -- The AM who clicked Link.
    linked_by           VARCHAR(255) NULL,
    created_on          TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    updated_on          TIMESTAMP(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
                                     ON UPDATE CURRENT_TIMESTAMP(6),
    INDEX idx_pending_meeting_link_updated_on (updated_on)
);
