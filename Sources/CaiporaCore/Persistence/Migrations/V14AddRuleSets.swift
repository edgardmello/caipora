extension Database {
    /// Rule sets: named blocks of rules with a gate, placed in one or more
    /// folders. `rules.rule_set_id` says which set a rule is in; such a rule
    /// keeps a `folder_id` (the folder it was made in) only because the
    /// column can't be empty.
    func migrateV14AddRuleSets() throws {
        try exec(
            """
            CREATE TABLE rule_sets (
                id          TEXT PRIMARY KEY,
                name        TEXT NOT NULL,
                enabled     INTEGER NOT NULL DEFAULT 1,
                gate        TEXT NOT NULL DEFAULT '',
                stops_after INTEGER NOT NULL DEFAULT 0,
                created_at  TEXT NOT NULL
            );
            CREATE TABLE rule_set_folders (
                set_id    TEXT NOT NULL REFERENCES rule_sets(id) ON DELETE CASCADE,
                folder_id TEXT NOT NULL REFERENCES watched_folders(id) ON DELETE CASCADE,
                priority  INTEGER NOT NULL DEFAULT 0,
                enabled   INTEGER NOT NULL DEFAULT 1,
                PRIMARY KEY (set_id, folder_id)
            );
            ALTER TABLE rules ADD COLUMN rule_set_id TEXT REFERENCES rule_sets(id) ON DELETE CASCADE;
            CREATE INDEX idx_rules_rule_set ON rules(rule_set_id);
            CREATE INDEX idx_rule_set_folders_folder ON rule_set_folders(folder_id);
            """
        )
    }
}
