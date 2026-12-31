# M-Daily production data safety (owner requirement)
 
Applies to every change in this repository and to its connected production Supabase database (Branch Dashboard).

- Never delete, truncate, drop, reset, or reseed production tables to implement a UI change, upgrade, import, migration, or test. Never remove/disable the recovery triggers or journal as part of a change. Do not issue bulk DELETE statements to the production Data API.
- Development and testing must use a separate database/test fixture or an isolated temporary table, never production records. Keep Git code deployment separate from database data.
- Before an approved production data or schema change: verify the exact project, take a timestamped PRIVATE data checkpoint, record row counts for affected tables, confirm the checkpoint is readable, and use an additive/reversible migration. Do not commit production data, backups, credentials or secret keys to this public repository.
- Preserve primary keys, existing accounts, branch permissions, historical data, and user entries. Use scoped inserts/updates/upserts with an explicit conflict key; never implement an edit by clearing a table and recreating it.
- If removal of an individual record is explicitly requested, use the normal scoped workflow and retain a recovery journal entry. Bulk permission changes must be scoped to one confirmed user. Any exceptional bulk removal or destructive migration requires the owner's separate explicit approval, a verified backup and a tested recovery plan.
- After every deployment or database change, compare pre/post row counts, verify representative historical records, and test login, branch permissions, and normal save flows. Stop and investigate if counts unexpectedly decrease; do not disguise missing data with default or fabricated entries.
- Production recovery safeguards exist in the private mdaily_recovery schema. Do not expose this schema in the Data API or include its contents in GitHub.
- If a data-loss incident occurs, stop deployment, preserve current data and logs, identify a verified preincident backup, restore into isolation first, compare records by primary key, and merge verified missing data without overwriting newer records.
