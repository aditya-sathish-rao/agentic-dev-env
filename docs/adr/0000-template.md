# 00NN. Short title of the decision

- Status: Proposed
- Date: YYYY-MM-DD

<!--
Status is one of:
  - Proposed                     written, not yet adopted
  - Accepted                     in force
  - Superseded by [ADR-00NN](00NN-slug.md)   replaced by a later record
An accepted record may also carry `Amends` / `Amended by` links. Do not edit a decision
in place: write a new ADR and mark this one superseded.
-->

## Context

The forces at play: what the code does today, what broke or what the new requirement is,
and the alternatives that were considered. Enough that a reader who was not there can see
why the decision was not obvious.

## Decision

What this repository does now, in the present tense. Name the files, options and
mechanisms involved so the record can be checked against the tree.

## Consequences

What becomes easier, what becomes harder, and what is deliberately accepted or left
undone. Include the failure modes this decision now owns.

## Checks

Which test, gate, or invariant enforces the decision, and where it lives. Name the exact
command or file, for example `.githooks/check --all` or `tests/identity.test.sh`. When
nothing can enforce it, say so and say what a human has to re-check by hand.
