# Account purge API

When a customer's Account is deleted in Salesforce, call this API to erase what meet-app and
echo-backend hold about that customer's meetings:

- **Drive files**: every recording, transcript and smart notes file of the meeting. They are
  deleted permanently, without going to the trash.
- **echo-backend**: the MEDDPICC analysis and transcript copy of each meeting, and the
  proposals, approvals, history and snapshots of the Account's deals.
- **meet-app**: the meeting rows (deleted outright) and any pending meeting links for the
  Account.

Salesforce is not touched. Deleting the Account there already deleted its Opportunities and
the call activities that link to the files.

## After the purge

The Calendar events are kept. meet-app remembers each purged meeting's Meet space, which is an
opaque id and holds no customer data. A later change to the event therefore does not
register the meeting again. A recording, transcript or smart notes file that Meet delivers
after the purge is deleted from Drive instead of being attached.

## What is in scope

- **Meetings:** those linked to the Account (`meeting.account_id`) that **have ended**. Cancelled
  meetings are included.
- **Meetings that have not ended** are left in place and counted in `upcomingMeetings`. Run the
  purge again after they end.
- **Inbound calls linked only to a Lead** (no Account) are out of scope.

## Endpoint

```
POST /accounts/{accountId}/purge?dryRun={true|false}&limit={1-10}&afterMeetingId={cursor}
```

This route is served on the internal account purge listener (port 9096). It is published as
its own Choreo endpoint with Organization visibility, and the meet-app web app does not use it.

| Parameter | Where | Required | Meaning |
|---|---|---|---|
| `accountId` | path | yes | Salesforce Account Id, 15 or 18 characters. A 15-character id is matched as its 18-character form. |
| `dryRun` | query | **yes** | `true` only reports what would be deleted; `false` deletes. Leaving it out is a 400. |
| `limit` | query | no (5) | Most meetings per call, 1-10. |
| `afterMeetingId` | query | no (0) | The cursor: pass the previous response's `nextAfterMeetingId`. |
| `opportunityIds` | JSON body | no | The Account's Opportunity Ids as you knew them before the delete. It catches deals that neither meet-app nor echo-backend had linked to the Account. At most 500. |

Body example (optional; a call with no body is fine):

```json
{ "opportunityIds": ["0065g00000AbCdEAAV", "0065g00000FgHiJAAV"] }
```

## Who can call it

The Choreo gateway authenticates the caller, so the calling app must **subscribe** to this
endpoint in Choreo. meet-app then admits:

- **a service** whose OAuth2 client id (`azp` or `client_id` claim) is in meet-app's
  `accountPurgeAllowedClients` setting. Ask the meet-app team to add your client id.
- **a person in the SALES_ADMIN group**, for running it by hand or retrying it.

Anyone else gets 403, Sales team members included.

## Calling it until it is done

Each call handles one small batch, to keep it short of the gateway's 60-second limit; a
smaller `limit` keeps it shorter. Repeat the call with `afterMeetingId = nextAfterMeetingId`
until `nextAfterMeetingId` is absent. Send the same `opportunityIds` body on every call.

- **200** means every step of this batch succeeded.
- **502** returns the same body, but some step failed (`complete: false`). Each meeting's
  `status` says which step failed.
- **504** (gateway timeout) means the gateway stopped waiting. The batch may have deleted some
  files, analysis or rows before that, or may still be running.

For a 502 or 504, **repeat the same call with the same cursor**: every step is safe to repeat,
and files or rows that are already gone count as deleted. Limit the attempts and wait longer
between them.

If you gave up on a batch, run the whole loop again from `afterMeetingId=0` later. That
retry picks up the meetings that failed.

```bash
ACCOUNT=001XXXXXXXXXXXXXXX
CURSOR=0
ATTEMPT=0
while :; do
  RES=$(curl -sS -w '\n%{http_code}' -X POST \
    -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
    -d '{"opportunityIds":[]}' \
    "$BASE_URL/accounts/$ACCOUNT/purge?dryRun=false&limit=5&afterMeetingId=$CURSOR")
  CODE=$(tail -n1 <<<"$RES"); BODY=$(sed '$d' <<<"$RES")
  case "$CODE" in
    200) ;;
    502|504)                                   # retry the same cursor
      ATTEMPT=$((ATTEMPT + 1))
      [ "$ATTEMPT" -le 5 ] || { echo "giving up at cursor $CURSOR: $CODE $BODY"; exit 1; }
      sleep $((2 ** ATTEMPT)); continue ;;
    *) echo "failed: $CODE $BODY"; exit 1 ;;
  esac
  ATTEMPT=0
  CURSOR=$(jq -r '.nextAfterMeetingId // empty' <<<"$BODY")
  [ -z "$CURSOR" ] && break
done
```

## Response

```json
{
  "accountId": "001XXXXXXXXXXXXXXX",
  "dryRun": false,
  "complete": true,
  "meetings": [
    { "meetingId": 812, "startTime": "2026-10-01 10:00:00", "files": 3, "filesAlreadyGone": 0, "status": "PURGED" }
  ],
  "echoOpportunityIds": ["0065g00000AbCdEAAV"],
  "pendingLinksDeleted": 0,
  "upcomingMeetings": 1,
  "nextAfterMeetingId": null
}
```

| Field | Meaning |
|---|---|
| `complete` | `true` when every step of the batch succeeded; it is always `true` in a dry run. |
| `meetings[].status` | One of the statuses below. |
| `echoOpportunityIds` | The deals echo-backend erased in this batch, including ones it found under the Account itself. |
| `pendingLinksDeleted` | Pending meeting links deleted. Reported on the last batch only. |
| `upcomingMeetings` | Meetings of the Account that have not ended and were left in place. Reported on the last batch only. |
| `nextAfterMeetingId` | The cursor for the next call. When it is absent, this was the last batch. |

The possible values of `meetings[].status`:

| Status | Meaning |
|---|---|
| `WOULD_PURGE` | Dry run only: this meeting would be erased. |
| `PURGED` | The files, the analysis and the rows are gone. |
| `DRIVE_DELETE_FAILED` | A Drive file could not be deleted. Some of the meeting's other files may already be deleted; echo-backend and the rows were not touched. Retry the call. |
| `ECHO_PURGE_FAILED` | The files are gone, but echo-backend did not erase the analysis. The rows are kept so that a retry can finish. |
| `NEW_FILES_ARRIVED` | Meet delivered another file while the meeting was being purged. The rows are kept; retry the call to delete that file too. |
| `DB_DELETE_FAILED` | The files and the analysis are gone, but the meeting's rows were not deleted. |

## Errors

| Code | When |
|---|---|
| 400 | `dryRun` is missing, an id is malformed, `limit` is outside 1-10, there are more than 500 `opportunityIds`, or the body has the wrong type. |
| 401 | The `x-jwt-assertion` from the gateway is missing or invalid. |
| 403 | The caller is neither an allowed service nor a Sales admin. |
| 500 | The Account's meetings could not be read. Nothing was deleted. |
| 502 | Some step of the batch failed. See above. |
| 504 | The gateway timed out. Some deletes may have completed; repeat the same call. |
| 503 | `dryRun=false`, but meet-app has no echo-backend connection configured. Nothing was deleted. |
