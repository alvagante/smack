# Pending: Evict process and connection events first at the event row cap

- **Date**: 2026-12-11
- **Status**: accepted
- **Tags**: architecture
- **Author**: Alessandro Franceschi <al@lab42.it>

## Context

Process and connection events filled the 100,000-row cap and evicted rare events within about two days, below the 7-day retention.

## Decision

Over the cap, delete the oldest process and connection events first, then the oldest of any kind. Retention still applies to all. No new Setting.

## Consequences

Rare events last the whole retention. Process and connection history on the Timeline goes back slightly less far.

## What would end this

Users losing the process history they rely on because rare events take most of the cap.

## Alternatives Considered

1. Raise the cap: about 30 MB per 100,000 rows and it only delays the problem.
