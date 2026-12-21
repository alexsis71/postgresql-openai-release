# Moving to a fresh 0.4.9 installation

[Русский](ru/migration_guide.md)

There is no in-place upgrade script. Do not drop extensions, reuse an old data volume or load the previous extension tables into the new database.

1. Back up the existing database and verify restoration separately. Inventory application objects, grants, model profiles, approved Skill versions and bindings. Preserve prior verification results with their original versions.
2. Follow the [installation guide](../README.md#installation) for a separate database. Recreate application schemas and data, configure profiles and grants, then capture fresh catalog snapshots.
3. Review each Skill. Move external test requirements into your own acceptance process. The publication API rejects the `verification` field. Publish approved versions and bind them explicitly. Remove dependencies on `ai.skill_verification` and the old optimizer field `requires_independent_verification` from clients.
4. Recreate open drafts. Compare object definitions, behavior, privileges and results against known examples. Keep the old database available until the owner approves cutover and a rollback plan.
