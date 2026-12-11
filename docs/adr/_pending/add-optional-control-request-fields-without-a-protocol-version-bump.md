# Pending: Add optional control request fields without a protocol version bump

- **Date**: 2026-12-11
- **Status**: accepted
- **Tags**: architecture
- **Author**: Alessandro Franceschi <al@lab42.it>

## Context

Spec 009 added `format` (baseline export) and `history` (who) to the control request. The app rejects unknown keys.

## Decision

Keep protocol version 2. New fields are optional and allowed only for their operation. An older app answers invalidRequest; for --history the CLI says to update Smack.

## Consequences

Existing clients keep working. A newer CLI against an older app fails with an error instead of a version mismatch; --format facts has no dedicated update message.

## What would end this

A client that has to detect support before sending a request, which needs a version or capability answer.

## Alternatives Considered

1. Bump the protocol version: rejects every newer CLI request, including unchanged ones.
