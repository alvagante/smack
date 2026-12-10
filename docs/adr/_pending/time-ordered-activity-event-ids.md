# Pending: Time-ordered activity event ids

- **Date**: 2026-12-10
- **Status**: accepted
- **Tags**: database, history, performance
- **Author**: Alessandro Franceschi <al@lab42.it>

## Context

The events table uses the event id as its TEXT primary key. The id was a 64-character sha256 hex digest, so its key index received inserts on random pages. At the 100,000-row cap, every insert also causes a prune on another random page. Measured on 2026-12-10, this was 24% of Smack's own WAL frames (about 6.3 GB a day in total).

## Decision

ActivityEvent.makeID returns a zero-padded 10-digit Unix second, a hyphen, and the first 16 bytes of the same sha256 digest in hex (43 characters). The seed is unchanged, so dedupe and idempotent replay are unchanged. No schema migration: existing ids stay valid and leave through retention and the row cap.

## Consequences

New inserts and prunes touch the end and start of the key index. The id format visible through the CLI and IPC changes from 64 hex characters to <second>-<32 hex>. It stays opaque and deterministic. For about 2 days after upgrade, prunes still delete old random-hex ids. The digest is truncated to 128 bits, which is enough for a per-second key.

## What would end this

A consumer must parse or compare ids across Smack versions, or the events table gets a migration that can key rows by timestamp directly.

## Alternatives Considered

1. Rebuild events as WITHOUT ROWID keyed by (timestamp, id): needs a migration and a backup of the database
1. Keep the TEXT id with an INTEGER rowid key and a UNIQUE index on id: the unique index stays random
1. Keep the hash-only id and prune less often: only halves the cost
