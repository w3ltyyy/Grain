package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	_ "modernc.org/sqlite"
)

// Snapshot — зашифрованный снимок библиотеки одного устройства.
type Snapshot struct {
	Device    string
	Version   int64
	UpdatedAt time.Time
	Blob      []byte
}

var (
	ErrNotFound       = errors.New("not found")
	ErrTooManyDevices = errors.New("too many devices")
)

// Store — хранилище. Сейчас SQLite; при росте аудитории его можно заменить
// на Postgres, не трогая API.
type Store interface {
	// PutSnapshot сохраняет снимок и возвращает его версию — монотонный
	// счётчик всего сервера, по нему устройства забирают только новое.
	PutSnapshot(ctx context.Context, space, device string, blob []byte, maxDevices int) (int64, error)
	// Snapshots — снимки пространства с версией больше since и наибольшая
	// версия в пространстве.
	Snapshots(ctx context.Context, space string, since int64) ([]Snapshot, int64, error)
	// Devices — устройства, чьи снимки сейчас лежат в пространстве. По
	// этому списку клиенты узнают об отвязанных: удалённый снимок в выдаче
	// «новее since» не появится никогда.
	Devices(ctx context.Context, space string) ([]string, error)
	DeleteSnapshot(ctx context.Context, space, device string) error

	PutPairing(ctx context.Context, lookup string, payload []byte, expires time.Time) error
	// TakePairing отдаёт пропуск и сразу удаляет его: он одноразовый.
	TakePairing(ctx context.Context, lookup string, now time.Time) ([]byte, error)

	// Cleanup убирает просроченные пропуски и заброшенные пространства.
	Cleanup(ctx context.Context, now time.Time, idle time.Duration) error
	Close() error
}

type sqliteStore struct {
	db *sql.DB
}

func OpenSQLite(path string) (Store, error) {
	// _txlock=immediate: пишущая транзакция сразу берёт блокировку записи.
	// Иначе транзакция «прочитать, потом записать» падала с «database is
	// locked», если между её шагами успевал записать другой запрос.
	dsn := fmt.Sprintf("file:%s?_txlock=immediate&_pragma=journal_mode(WAL)&_pragma=busy_timeout(10000)&_pragma=synchronous(NORMAL)&_pragma=foreign_keys(ON)", path)
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// SQLite пишет одним писателем; несколько соединений — для чтения.
	db.SetMaxOpenConns(8)
	db.SetConnMaxIdleTime(5 * time.Minute)
	schema := `
	CREATE TABLE IF NOT EXISTS counter (id INTEGER PRIMARY KEY CHECK (id = 1), value INTEGER NOT NULL);
	INSERT OR IGNORE INTO counter (id, value) VALUES (1, 0);
	CREATE TABLE IF NOT EXISTS snapshots (
		space TEXT NOT NULL,
		device TEXT NOT NULL,
		version INTEGER NOT NULL,
		updated_at INTEGER NOT NULL,
		blob BLOB NOT NULL,
		PRIMARY KEY (space, device)
	) WITHOUT ROWID;
	CREATE INDEX IF NOT EXISTS snapshots_space_version ON snapshots (space, version);
	CREATE TABLE IF NOT EXISTS pairings (
		lookup TEXT PRIMARY KEY,
		expires_at INTEGER NOT NULL,
		payload BLOB NOT NULL
	) WITHOUT ROWID;
	CREATE INDEX IF NOT EXISTS pairings_expires ON pairings (expires_at);`
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		return nil, fmt.Errorf("schema: %w", err)
	}
	return &sqliteStore{db: db}, nil
}

func (s *sqliteStore) PutSnapshot(ctx context.Context, space, device string, blob []byte, maxDevices int) (int64, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()

	var others int
	if err := tx.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM snapshots WHERE space = ? AND device != ?`, space, device,
	).Scan(&others); err != nil {
		return 0, err
	}
	if others >= maxDevices {
		return 0, ErrTooManyDevices
	}
	var version int64
	if err := tx.QueryRowContext(ctx,
		`UPDATE counter SET value = value + 1 WHERE id = 1 RETURNING value`,
	).Scan(&version); err != nil {
		return 0, err
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO snapshots (space, device, version, updated_at, blob) VALUES (?, ?, ?, ?, ?)
		ON CONFLICT (space, device) DO UPDATE SET
			version = excluded.version, updated_at = excluded.updated_at, blob = excluded.blob`,
		space, device, version, time.Now().Unix(), blob,
	); err != nil {
		return 0, err
	}
	return version, tx.Commit()
}

func (s *sqliteStore) Snapshots(ctx context.Context, space string, since int64) ([]Snapshot, int64, error) {
	rows, err := s.db.QueryContext(ctx,
		`SELECT device, version, updated_at, blob FROM snapshots WHERE space = ? AND version > ? ORDER BY version`,
		space, since)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	var list []Snapshot
	for rows.Next() {
		var snap Snapshot
		var updated int64
		if err := rows.Scan(&snap.Device, &snap.Version, &updated, &snap.Blob); err != nil {
			return nil, 0, err
		}
		snap.UpdatedAt = time.Unix(updated, 0)
		list = append(list, snap)
	}
	if err := rows.Err(); err != nil {
		return nil, 0, err
	}
	var latest sql.NullInt64
	if err := s.db.QueryRowContext(ctx,
		`SELECT MAX(version) FROM snapshots WHERE space = ?`, space,
	).Scan(&latest); err != nil {
		return nil, 0, err
	}
	return list, latest.Int64, nil
}

func (s *sqliteStore) Devices(ctx context.Context, space string) ([]string, error) {
	rows, err := s.db.QueryContext(ctx, `SELECT device FROM snapshots WHERE space = ? ORDER BY device`, space)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	devices := []string{}
	for rows.Next() {
		var device string
		if err := rows.Scan(&device); err != nil {
			return nil, err
		}
		devices = append(devices, device)
	}
	return devices, rows.Err()
}

func (s *sqliteStore) DeleteSnapshot(ctx context.Context, space, device string) error {
	_, err := s.db.ExecContext(ctx, `DELETE FROM snapshots WHERE space = ? AND device = ?`, space, device)
	return err
}

func (s *sqliteStore) PutPairing(ctx context.Context, lookup string, payload []byte, expires time.Time) error {
	_, err := s.db.ExecContext(ctx,
		`INSERT OR REPLACE INTO pairings (lookup, expires_at, payload) VALUES (?, ?, ?)`,
		lookup, expires.Unix(), payload)
	return err
}

func (s *sqliteStore) TakePairing(ctx context.Context, lookup string, now time.Time) ([]byte, error) {
	var payload []byte
	err := s.db.QueryRowContext(ctx,
		`DELETE FROM pairings WHERE lookup = ? AND expires_at > ? RETURNING payload`,
		lookup, now.Unix(),
	).Scan(&payload)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, ErrNotFound
	}
	return payload, err
}

func (s *sqliteStore) Cleanup(ctx context.Context, now time.Time, idle time.Duration) error {
	if _, err := s.db.ExecContext(ctx, `DELETE FROM pairings WHERE expires_at <= ?`, now.Unix()); err != nil {
		return err
	}
	_, err := s.db.ExecContext(ctx, `
		DELETE FROM snapshots WHERE space IN (
			SELECT space FROM snapshots GROUP BY space HAVING MAX(updated_at) < ?
		)`, now.Add(-idle).Unix())
	return err
}

func (s *sqliteStore) Close() error { return s.db.Close() }
