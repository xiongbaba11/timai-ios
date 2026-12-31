import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class TiMaiDatabase {
    public static let shared = TiMaiDatabase()

    public let databaseURL: URL
    private let readOnly: Bool
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "io.xiongbaba.timai.sqlite", qos: .userInitiated)

    public init(url: URL = AppGroupConstants.databaseURL, readOnly: Bool = false) {
        self.databaseURL = url
        self.readOnly = readOnly
        openAndMigrateIfNeeded()
        if !readOnly {
            seedBuiltInSampleIfEmpty()
        }
    }

    deinit {
        if let db = db {
            sqlite3_close(db)
        }
    }

    private func openAndMigrateIfNeeded() {
        queue.sync {
            let dir = databaseURL.deletingLastPathComponent()
            if !readOnly {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let flags: Int32 = readOnly
                ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
                : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
            var handle: OpaquePointer?
            let rc = sqlite3_open_v2(databaseURL.path, &handle, flags, nil)
            guard rc == SQLITE_OK, let handle = handle else {
                if let handle = handle { sqlite3_close(handle) }
                self.db = nil
                return
            }
            self.db = handle
            sqlite3_busy_timeout(handle, 3000)

            guard !readOnly else { return }
            executeSQL("PRAGMA journal_mode = WAL;")
            executeSQL("PRAGMA synchronous = NORMAL;")
            executeSQL("PRAGMA foreign_keys = ON;")

            let schema = """
            CREATE TABLE IF NOT EXISTS question_banks (
                tid TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                desc TEXT NOT NULL DEFAULT '',
                bank_type INTEGER NOT NULL DEFAULT 1,
                question_count INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL,
                version TEXT NOT NULL DEFAULT '1',
                source_info TEXT NOT NULL DEFAULT ''
            );

            CREATE TABLE IF NOT EXISTS questions (
                qid TEXT PRIMARY KEY,
                tid TEXT NOT NULL,
                question TEXT NOT NULL,
                options_json TEXT NOT NULL DEFAULT '[]',
                answer TEXT NOT NULL,
                timu_type INTEGER NOT NULL DEFAULT 0,
                is_wrong INTEGER NOT NULL DEFAULT 0,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                note TEXT NOT NULL DEFAULT '',
                sort_order INTEGER NOT NULL DEFAULT 0,
                FOREIGN KEY(tid) REFERENCES question_banks(tid) ON DELETE CASCADE
            );

            CREATE INDEX IF NOT EXISTS idx_questions_tid_order ON questions(tid, sort_order);
            CREATE INDEX IF NOT EXISTS idx_questions_tid_type ON questions(tid, timu_type);

            CREATE TABLE IF NOT EXISTS exercise_positions (
                key TEXT PRIMARY KEY,
                tid TEXT NOT NULL,
                mode TEXT NOT NULL,
                timu_types TEXT NOT NULL,
                sort_mode INTEGER NOT NULL DEFAULT 0,
                current_index INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS explanations (
                cache_key TEXT PRIMARY KEY,
                explain_text TEXT NOT NULL,
                created_at REAL NOT NULL,
                read_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS screen_area_config (
                id INTEGER PRIMARY KEY CHECK(id = 1),
                top_ratio REAL NOT NULL DEFAULT 0.12,
                bottom_ratio REAL NOT NULL DEFAULT 0.58,
                left_ratio REAL NOT NULL DEFAULT 0.03,
                right_ratio REAL NOT NULL DEFAULT 0.97,
                start_id INTEGER NOT NULL DEFAULT 1,
                unit_num INTEGER NOT NULL DEFAULT 5,
                unit_height INTEGER NOT NULL DEFAULT 10
            );

            CREATE TABLE IF NOT EXISTS app_attributes (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """
            executeSQL(schema)
        }
    }

    @discardableResult
    private func executeSQL(_ sql: String) -> Bool {
        guard let db = db else { return false }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if let errMsg = errMsg {
            sqlite3_free(errMsg)
        }
        return rc == SQLITE_OK
    }

    // MARK: - Question Banks

    public func fetchBanks() -> [QuestionBank] {
        queue.sync {
            guard let db = db else { return [] }
            let sql = "SELECT tid, title, desc, bank_type, question_count, updated_at, version, source_info FROM question_banks ORDER BY updated_at DESC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            var results: [QuestionBank] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let tid = colText(stmt, 0)
                let title = colText(stmt, 1)
                let desc = colText(stmt, 2)
                let bankType = BankSourceType(rawValue: Int(sqlite3_column_int(stmt, 3))) ?? .localImport
                let count = Int(sqlite3_column_int(stmt, 4))
                let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
                let version = colText(stmt, 6)
                let sourceInfo = colText(stmt, 7)
                results.append(QuestionBank(
                    tid: tid, title: title, desc: desc, bankType: bankType,
                    questionCount: count, updatedAt: updatedAt, version: version, sourceInfo: sourceInfo
                ))
            }
            return results
        }
    }

    public func fetchBank(tid: String) -> QuestionBank? {
        fetchBanks().first { $0.tid == tid }
    }

    @discardableResult
    public func saveBank(_ bank: QuestionBank, questions: [QuestionItem], replaceExisting: Bool = true) -> Bool {
        guard !readOnly else { return false }
        return queue.sync {
            guard let db = db else { return false }
            executeSQL("BEGIN IMMEDIATE TRANSACTION;")
            if replaceExisting {
                deleteRows(sql: "DELETE FROM questions WHERE tid = ?;", bind: [bank.tid])
            }
            let upsertSQL = """
            INSERT INTO question_banks (tid, title, desc, bank_type, question_count, updated_at, version, source_info)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(tid) DO UPDATE SET
                title = excluded.title,
                desc = excluded.desc,
                bank_type = excluded.bank_type,
                question_count = excluded.question_count,
                updated_at = excluded.updated_at,
                version = excluded.version,
                source_info = excluded.source_info;
            """
            var bankStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, upsertSQL, -1, &bankStmt, nil) == SQLITE_OK, let bankStmt = bankStmt else {
                executeSQL("ROLLBACK;")
                return false
            }
            bindText(bankStmt, 1, bank.tid)
            bindText(bankStmt, 2, bank.title)
            bindText(bankStmt, 3, bank.desc)
            sqlite3_bind_int(bankStmt, 4, Int32(bank.bankType.rawValue))
            sqlite3_bind_int(bankStmt, 5, Int32(questions.count))
            sqlite3_bind_double(bankStmt, 6, bank.updatedAt.timeIntervalSince1970)
            bindText(bankStmt, 7, bank.version)
            bindText(bankStmt, 8, bank.sourceInfo)
            let bankOK = sqlite3_step(bankStmt) == SQLITE_DONE
            sqlite3_finalize(bankStmt)
            guard bankOK else {
                executeSQL("ROLLBACK;")
                return false
            }

            let qSQL = """
            INSERT OR REPLACE INTO questions
            (qid, tid, question, options_json, answer, timu_type, is_wrong, is_favorite, note, sort_order)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var qStmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, qSQL, -1, &qStmt, nil) == SQLITE_OK, let qStmt = qStmt else {
                executeSQL("ROLLBACK;")
                return false
            }
            defer { sqlite3_finalize(qStmt) }
            let encoder = JSONEncoder()
            for (idx, item) in questions.enumerated() {
                sqlite3_reset(qStmt)
                sqlite3_clear_bindings(qStmt)
                let optData = (try? encoder.encode(item.options)) ?? Data("[]".utf8)
                let optJSON = String(data: optData, encoding: .utf8) ?? "[]"
                bindText(qStmt, 1, item.qid)
                bindText(qStmt, 2, bank.tid)
                bindText(qStmt, 3, item.question)
                bindText(qStmt, 4, optJSON)
                bindText(qStmt, 5, item.answer)
                sqlite3_bind_int(qStmt, 6, Int32(item.type.rawValue))
                sqlite3_bind_int(qStmt, 7, item.isWrong ? 1 : 0)
                sqlite3_bind_int(qStmt, 8, item.isFavorite ? 1 : 0)
                bindText(qStmt, 9, item.note)
                sqlite3_bind_int(qStmt, 10, Int32(idx))
                if sqlite3_step(qStmt) != SQLITE_DONE {
                    executeSQL("ROLLBACK;")
                    return false
                }
            }
            executeSQL("COMMIT;")
            return true
        }
    }

    public func renameBank(tid: String, newTitle: String, newDesc: String? = nil) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let sql = newDesc == nil
                ? "UPDATE question_banks SET title = ?, updated_at = ? WHERE tid = ?;"
                : "UPDATE question_banks SET title = ?, desc = ?, updated_at = ? WHERE tid = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, newTitle)
            if let desc = newDesc {
                bindText(stmt, 2, desc)
                sqlite3_bind_double(stmt, 3, Date().timeIntervalSince1970)
                bindText(stmt, 4, tid)
            } else {
                sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
                bindText(stmt, 3, tid)
            }
            sqlite3_step(stmt)
        }
    }

    public func deleteBank(tid: String) {
        guard !readOnly else { return }
        queue.sync {
            deleteRows(sql: "DELETE FROM questions WHERE tid = ?;", bind: [tid])
            deleteRows(sql: "DELETE FROM exercise_positions WHERE tid = ?;", bind: [tid])
            deleteRows(sql: "DELETE FROM explanations WHERE cache_key LIKE ?;", bind: ["\(tid):%"])
            deleteRows(sql: "DELETE FROM question_banks WHERE tid = ?;", bind: [tid])
        }
    }

    // MARK: - Questions

    public func fetchQuestions(tid: String? = nil, typeFilter: QuestionType? = nil, wrongOnly: Bool = false, favoriteOnly: Bool = false) -> [QuestionItem] {
        queue.sync {
            guard let db = db else { return [] }
            var clauses: [String] = []
            var bindings: [String] = []
            if let tid = tid {
                clauses.append("tid = ?")
                bindings.append(tid)
            }
            if let typeFilter = typeFilter {
                clauses.append("timu_type = \(typeFilter.rawValue)")
            }
            if wrongOnly { clauses.append("is_wrong = 1") }
            if favoriteOnly { clauses.append("is_favorite = 1") }
            let whereClause = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
            let sql = "SELECT qid, tid, question, options_json, answer, timu_type, is_wrong, is_favorite, note, sort_order FROM questions\(whereClause) ORDER BY sort_order ASC;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            for (i, val) in bindings.enumerated() {
                bindText(stmt, Int32(i + 1), val)
            }
            let decoder = JSONDecoder()
            var items: [QuestionItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let qid = colText(stmt, 0)
                let bankId = colText(stmt, 1)
                let q = colText(stmt, 2)
                let optStr = colText(stmt, 3)
                let options = (try? decoder.decode([String].self, from: Data(optStr.utf8))) ?? []
                let ans = colText(stmt, 4)
                let qType = QuestionType(rawValue: Int(sqlite3_column_int(stmt, 5))) ?? .other
                let isWrong = sqlite3_column_int(stmt, 6) == 1
                let isFav = sqlite3_column_int(stmt, 7) == 1
                let note = colText(stmt, 8)
                let order = Int(sqlite3_column_int(stmt, 9))
                items.append(QuestionItem(
                    qid: qid, tid: bankId, question: q, options: options,
                    answer: ans, type: qType, isWrong: isWrong, isFavorite: isFav,
                    note: note, sortOrder: order
                ))
            }
            return items
        }
    }

    public func upsertQuestion(_ item: QuestionItem) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let sql = """
            INSERT INTO questions (qid, tid, question, options_json, answer, timu_type, is_wrong, is_favorite, note, sort_order)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(qid) DO UPDATE SET
                question = excluded.question,
                options_json = excluded.options_json,
                answer = excluded.answer,
                timu_type = excluded.timu_type,
                is_wrong = excluded.is_wrong,
                is_favorite = excluded.is_favorite,
                note = excluded.note,
                sort_order = excluded.sort_order;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            let optData = (try? JSONEncoder().encode(item.options)) ?? Data("[]".utf8)
            let optJSON = String(data: optData, encoding: .utf8) ?? "[]"
            bindText(stmt, 1, item.qid)
            bindText(stmt, 2, item.tid)
            bindText(stmt, 3, item.question)
            bindText(stmt, 4, optJSON)
            bindText(stmt, 5, item.answer)
            sqlite3_bind_int(stmt, 6, Int32(item.type.rawValue))
            sqlite3_bind_int(stmt, 7, item.isWrong ? 1 : 0)
            sqlite3_bind_int(stmt, 8, item.isFavorite ? 1 : 0)
            bindText(stmt, 9, item.note)
            sqlite3_bind_int(stmt, 10, Int32(item.sortOrder))
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
            recalcQuestionCountLocked(tid: item.tid)
        }
    }

    public func deleteQuestion(qid: String, tid: String) {
        guard !readOnly else { return }
        queue.sync {
            deleteRows(sql: "DELETE FROM questions WHERE qid = ?;", bind: [qid])
            deleteRows(sql: "DELETE FROM explanations WHERE cache_key = ?;", bind: ["\(tid):\(qid)"])
            recalcQuestionCountLocked(tid: tid)
        }
    }

    public func setQuestionFlag(qid: String, isWrong: Bool? = nil, isFavorite: Bool? = nil) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            if let isWrong = isWrong {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE questions SET is_wrong = ? WHERE qid = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt {
                    sqlite3_bind_int(stmt, 1, isWrong ? 1 : 0)
                    bindText(stmt, 2, qid)
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
            }
            if let isFavorite = isFavorite {
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "UPDATE questions SET is_favorite = ? WHERE qid = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt {
                    sqlite3_bind_int(stmt, 1, isFavorite ? 1 : 0)
                    bindText(stmt, 2, qid)
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
            }
        }
    }

    public func clearWrongBook(tid: String) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE questions SET is_wrong = 0 WHERE tid = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt {
                bindText(stmt, 1, tid)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func clearFavorites(tid: String) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "UPDATE questions SET is_favorite = 0 WHERE tid = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt {
                bindText(stmt, 1, tid)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    public func clearPositions(tid: String) {
        guard !readOnly else { return }
        queue.sync {
            deleteRows(sql: "DELETE FROM exercise_positions WHERE tid = ?;", bind: [tid])
        }
    }

    public func fetchStats(tid: String) -> BankTypeStats {
        let items = fetchQuestions(tid: tid)
        var stats = BankTypeStats()
        stats.total = items.count
        for q in items {
            if q.isWrong { stats.wrongCount += 1 }
            if q.isFavorite { stats.favoriteCount += 1 }
            stats.countsByType[q.type, default: 0] += 1
        }
        return stats
    }

    private func recalcQuestionCountLocked(tid: String) {
        guard let db = db else { return }
        var stmt: OpaquePointer?
        let sql = "UPDATE question_banks SET question_count = (SELECT COUNT(*) FROM questions WHERE tid = ?), updated_at = ? WHERE tid = ?;"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt {
            bindText(stmt, 1, tid)
            sqlite3_bind_double(stmt, 2, Date().timeIntervalSince1970)
            bindText(stmt, 3, tid)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    // MARK: - Exercise Positions

    public func fetchPosition(tid: String, mode: ExerciseMode, timuTypes: String = "all", sortMode: ExerciseSortOrder = .sequential) -> Int {
        queue.sync {
            guard let db = db else { return 0 }
            let key = ExercisePosition.makeKey(tid: tid, mode: mode, timuTypes: timuTypes, sortMode: sortMode)
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT current_index FROM exercise_positions WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, key)
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }

    public func savePosition(_ pos: ExercisePosition) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let sql = """
            INSERT INTO exercise_positions (key, tid, mode, timu_types, sort_mode, current_index, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET current_index = excluded.current_index, updated_at = excluded.updated_at;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, pos.key)
            bindText(stmt, 2, pos.tid)
            bindText(stmt, 3, pos.mode.rawValue)
            bindText(stmt, 4, pos.timuTypes)
            sqlite3_bind_int(stmt, 5, Int32(pos.sortMode.rawValue))
            sqlite3_bind_int(stmt, 6, Int32(pos.currentIndex))
            sqlite3_bind_double(stmt, 7, pos.updatedAt.timeIntervalSince1970)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Explanations Cache

    public func fetchExplanation(cacheKey: String) -> String? {
        queue.sync {
            guard let db = db else { return nil }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT explain_text FROM explanations WHERE cache_key = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, cacheKey)
            return sqlite3_step(stmt) == SQLITE_ROW ? colText(stmt, 0) : nil
        }
    }

    public func saveExplanation(cacheKey: String, text: String) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let now = Date().timeIntervalSince1970
            let sql = """
            INSERT INTO explanations (cache_key, explain_text, created_at, read_at)
            VALUES (?, ?, ?, ?)
            ON CONFLICT(cache_key) DO UPDATE SET explain_text = excluded.explain_text, read_at = excluded.read_at;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, cacheKey)
            bindText(stmt, 2, text)
            sqlite3_bind_double(stmt, 3, now)
            sqlite3_bind_double(stmt, 4, now)
            sqlite3_step(stmt)
        }
    }

    public func clearAllExplanations() {
        guard !readOnly else { return }
        _ = queue.sync {
            executeSQL("DELETE FROM explanations;")
        }
    }

    public func explanationCacheCount() -> Int {
        queue.sync {
            guard let db = db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM explanations;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return 0 }
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }

    // MARK: - Screen Area Config

    public func fetchScreenArea() -> ScreenAreaConfig {
        queue.sync {
            guard let db = db else { return .default }
            let sql = "SELECT top_ratio, bottom_ratio, left_ratio, right_ratio, start_id, unit_num, unit_height FROM screen_area_config WHERE id = 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return .default }
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return ScreenAreaConfig(
                    topRatio: sqlite3_column_double(stmt, 0),
                    bottomRatio: sqlite3_column_double(stmt, 1),
                    leftRatio: sqlite3_column_double(stmt, 2),
                    rightRatio: sqlite3_column_double(stmt, 3),
                    startId: Int(sqlite3_column_int(stmt, 4)),
                    unitNum: Int(sqlite3_column_int(stmt, 5)),
                    unitHeight: Int(sqlite3_column_int(stmt, 6))
                )
            }
            return .default
        }
    }

    public func saveScreenArea(_ config: ScreenAreaConfig) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let sql = """
            INSERT INTO screen_area_config (id, top_ratio, bottom_ratio, left_ratio, right_ratio, start_id, unit_num, unit_height)
            VALUES (1, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                top_ratio = excluded.top_ratio,
                bottom_ratio = excluded.bottom_ratio,
                left_ratio = excluded.left_ratio,
                right_ratio = excluded.right_ratio,
                start_id = excluded.start_id,
                unit_num = excluded.unit_num,
                unit_height = excluded.unit_height;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, config.topRatio)
            sqlite3_bind_double(stmt, 2, config.bottomRatio)
            sqlite3_bind_double(stmt, 3, config.leftRatio)
            sqlite3_bind_double(stmt, 4, config.rightRatio)
            sqlite3_bind_int(stmt, 5, Int32(config.startId))
            sqlite3_bind_int(stmt, 6, Int32(config.unitNum))
            sqlite3_bind_int(stmt, 7, Int32(config.unitHeight))
            sqlite3_step(stmt)
        }
    }

    // MARK: - Attributes KV

    public func getAttribute(_ key: String) -> String? {
        queue.sync {
            guard let db = db else { return nil }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value FROM app_attributes WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, key)
            return sqlite3_step(stmt) == SQLITE_ROW ? colText(stmt, 0) : nil
        }
    }

    public func setAttribute(_ key: String, value: String) {
        guard !readOnly else { return }
        queue.sync {
            guard let db = db else { return }
            let sql = "INSERT INTO app_attributes (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, 1, key)
            bindText(stmt, 2, value)
            sqlite3_step(stmt)
        }
    }

    // MARK: - Backup & Restore

    public func exportBackup(bankIDs: Set<String>) -> BackupArchive {
        let allBanks = fetchBanks().filter { bankIDs.contains($0.tid) }
        var entries: [BackupBankEntry] = []
        for bank in allBanks {
            let qs = fetchQuestions(tid: bank.tid)
            let explains = qs.compactMap { q -> ExplanationRecord? in
                guard let txt = fetchExplanation(cacheKey: q.explainCacheKey) else { return nil }
                return ExplanationRecord(cacheKey: q.explainCacheKey, explainText: txt)
            }
            entries.append(BackupBankEntry(bank: bank, questions: qs, explanations: explains))
        }
        return BackupArchive(banks: entries)
    }

    public func restoreBackup(_ archive: BackupArchive) -> (importedBanks: Int, importedQuestions: Int) {
        guard !readOnly else { return (0, 0) }
        var bankCount = 0
        var qCount = 0
        for entry in archive.banks {
            if saveBank(entry.bank, questions: entry.questions, replaceExisting: true) {
                bankCount += 1
                qCount += entry.questions.count
                for exp in entry.explanations {
                    saveExplanation(cacheKey: exp.cacheKey, text: exp.explainText)
                }
            }
        }
        return (bankCount, qCount)
    }

    // MARK: - Seed Sample Bank

    private func seedBuiltInSampleIfEmpty() {
        let existing = getAttribute("tm.seeded_v1")
        if existing == "1" || !fetchBanks().isEmpty { return }
        let sampleID = "sample-timai-guide-v1"
        let sampleBank = QuestionBank(
            tid: sampleID,
            title: "题脉体验示例题库",
            desc: "内置 8 道示例题目，涵盖单选/多选/判断/填空/简答，方便立即体验搜题与刷题。",
            bankType: .builtInSample,
            questionCount: 8,
            updatedAt: Date(),
            version: "1.0",
            sourceInfo: "内置示例"
        )
        let samples: [QuestionItem] = [
            QuestionItem(
                qid: "\(sampleID)-1", tid: sampleID,
                question: "中华人民共和国首都是哪座城市？",
                options: ["上海", "北京", "广州", "深圳"],
                answer: "B", type: .singleChoice,
                note: "北京是中华人民共和国的首都，全国政治、文化、国际交往、科技创新中心。"
            ),
            QuestionItem(
                qid: "\(sampleID)-2", tid: sampleID,
                question: "以下哪些属于 iOS 原生开发框架？",
                options: ["SwiftUI", "UIKit", "Vision", "Spring Boot"],
                answer: "ABC", type: .multiChoice,
                note: "SwiftUI、UIKit 与 Vision 均为 Apple 官方提供的 iOS 原生框架；Spring Boot 是 Java 服务端框架。"
            ),
            QuestionItem(
                qid: "\(sampleID)-3", tid: sampleID,
                question: "题脉支持完全离线在本地设备上进行文字识别和题库搜索。",
                options: ["正确", "错误"],
                answer: "正确", type: .trueFalse,
                note: "题脉使用 Apple Vision 框架与本地 SQLite 倒排索引，无需联网即可快速搜题。"
            ),
            QuestionItem(
                qid: "\(sampleID)-4", tid: sampleID,
                question: "水的化学分子式是 ____。",
                options: [],
                answer: "H2O", type: .fillBlank,
                note: "水由两个氢原子和一个氧原子组成。"
            ),
            QuestionItem(
                qid: "\(sampleID)-5", tid: sampleID,
                question: "计算机中 CPU 的中文全称是什么？",
                options: ["中央处理器", "随机存取存储器", "图形处理器", "只读存储器"],
                answer: "A", type: .singleChoice,
                note: "CPU 即 Central Processing Unit，中文为中央处理器。"
            ),
            QuestionItem(
                qid: "\(sampleID)-6", tid: sampleID,
                question: "下列哪些格式可以直接导入题脉作为本地题库？",
                options: ["TXT", "XLSX", "CSV", "JSON"],
                answer: "ABCD", type: .multiChoice,
                note: "题脉原生支持 TXT、XLSX、CSV、JSON 以及 DOCX 纯文本提取。"
            ),
            QuestionItem(
                qid: "\(sampleID)-7", tid: sampleID,
                question: "最长公共子序列（LCS）算法要求匹配字符在原字符串中必须严格连续。",
                options: ["正确", "错误"],
                answer: "错误", type: .trueFalse,
                note: "LCS 允许跳过干扰字符（如 OCR 识别噪点），只要求保持相对顺序一致，因此非常适合搜题模糊匹配。"
            ),
            QuestionItem(
                qid: "\(sampleID)-8", tid: sampleID,
                question: "请简述倒排索引在本地搜题中的作用。",
                options: [],
                answer: "先通过关键词映射快速召回少量候选题目，大幅减少全量比对耗时，再用精确相似度算法排序。",
                type: .shortAnswer,
                note: "两阶段检索（召回 + 精排）兼顾毫秒级速度与高容错匹配率。"
            ),
        ]
        saveBank(sampleBank, questions: samples, replaceExisting: true)
        setAttribute("tm.seeded_v1", value: "1")
    }

    // MARK: - Helpers

    private func deleteRows(sql: String, bind values: [String]) {
        guard let db = db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt = stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, val) in values.enumerated() {
            bindText(stmt, Int32(i + 1), val)
        }
        sqlite3_step(stmt)
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func colText(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }
}
