# LETS_GO

This repo is a challenge (described [here](./PROBLEM.md)) solved by documenting the domain first (DDD), then encoding it in Postgres:


- OpenQuestions & Assumptions: find the questions [here](./QUESTIONS_ASSUMPTIONS.md), 
- Decisions & Trade-offs: find the documented trade-offs [here](./README.md#decisions--trade-offs).
- Architecture: use [ARCHITECTURE.md](./ARCHITECTURE.md) as the source-readable system map before implementation.


## About OpenQuestions & Assumptions

All questions should have three fields documented below each one of them:
- `[IMPACT]` — what design decision this forces
- `[ASSUMPTION]` — the chosen answer and its rationale
- `[ENFORCEMENT]` — how the database enforces it (per [A0](./QUESTIONS_ASSUMPTIONS.md#a-language-and-core-concepts): always the database, never application code)

Sometimes assumptions generate important trade-offs & decisions and should be documented in the README section.

All questions have a reference: A0, A1, B2, C2 … This is important for navigation between concepts and files.

## About Decisions & Trade-offs 

Every new trade-off or decision should use the same structure as [Decision 1 (JSONB)](./README.md#1-measurements-the-jsonb-approach): options with why each was rejected, the chosen one, then Advantages, Accepted Trade-offs & Risks, and Mitigation Strategies. Scope and tooling choices that are unlikely to be contested use the short form in [Scope and tooling choices](./README.md#scope-and-tooling-choices). Each decision is explained in one place (the README); QUESTIONS_ASSUMPTIONS links to it instead of restating it.

## Invariant: Never contradict A0

[A0](./QUESTIONS_ASSUMPTIONS.md#a-language-and-core-concepts) establishes that this is **the database layer of a live system**, exercised here through a CSV ingestion workflow, with **no application layer**. Rules must hold under concurrent writes. Every assumption, trade-off, and enforcement decision must be consistent with this: domain invariants live in the database (constraints, triggers, check constraints), not in application code (Zod, TypeScript, service classes). If a proposed assumption would require an app layer to enforce, reject it or reframe it as a database-level rule.




