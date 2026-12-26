<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Agent notes: Software Documentation Map (SDMap)

SDMap builds a map of a software release (its elements and the links
between them) from a snapshot of its sources, offline and
deterministically, and renders it into outputs. See the
[README](README.md) and [`docs/`](docs/) for the concepts.

The repository holds 45 separate Mix projects. Work in one project at a
time: read its `AGENTS.md` before you change it. Read other projects only
when the change crosses into them.

## Layout

| Folder | What | License |
|---|---|---|
| `spec/` | The open specification: data model, JSON Schemas | Apache-2.0, text CC-BY-4.0 |
| `sdk/` | Behaviours and helpers for plugins | Apache-2.0 |
| `core/` | Builds the map from snapshot and config | AGPL-3.0-only |
| `cli/` | The `sdmap` command, Mix release, shell functions | AGPL-3.0-only |
| `libs/*` | Parsers and helpers that several plugins share | AGPL-3.0-only |
| `plugins/*` | Connectors, analyzers, inferencers, outputs | AGPL-3.0-only |
| `tools/` | Repository checks (not published) | AGPL-3.0-only |
| `examples/` | Example the quick start of the README runs on (not published) | AGPL-3.0-only |
| `agents/` | Skill and snippet users copy into their own repositories | Apache-2.0 |

Dependencies point one way: `spec <- sdk <- core <- cli`; libraries and
plugins use `spec`, `sdk` and libraries; plugins never use each other; the
CLI bundles plugins and libraries. Siblings are declared with
`sdmap_dep/2` in `mix.exs`. `mix sdmap.check.deps` enforces this, and
`SdmapTools.Layout` defines it.

## Rules that hold everywhere

- Same snapshot, config and SDMap version give byte-identical output: sort
  by stable keys, derive IDs from content, never read the clock, network or
  environment during a build.
- Analyzed artifacts are untrusted: parse them, never execute or load them.
- Outputs know no language or framework: an analyzer marks what code does in
  the words of the specification. `mix sdmap.check.neutral` checks this.
- Analysis logic lives in the deepest shared layer where it is technically
  viable and makes sense. What holds for a whole language or format (in
  Java: lambdas, branches, return values, fields, collections, dispatch)
  belongs in a library that every analyzer uses; a plugin for one
  technology keeps only what is specific to that technology. Before you add
  a case to one analyzer, ask who else meets it, and look for an existing
  implementation to extend instead of writing a second one.
- One algorithm lives in one shared library. If another technology or
  language already has the same one (the same question and the same steps,
  not the same lines), move it to a library that both may depend on, in a
  pull request of its own with byte-identical output, and pass in what
  differs. If the steps differ, keep them apart and say why.
- Run time and output size grow at most (near-)linearly with the input.
  Prefer a lookup in an index or a result computed once; avoid comparing all
  pairs, a search or a rebuilt index per element, and appending to the end of
  a list in a loop. Work after a change depends on the size of the change
  where the step allows it. Where growth cannot be linear, bound it, and let
  the output say when the bound cut something.
- A fact about the map (call targets, callers, entries, effects) is computed
  in one place, and every output and query reads it from there.
- A change removes what it makes unused: functions, options, and the tests
  and docs that only served them. Public functions of `sdk/` and `spec/` go
  only with the owner's approval.
- A change to what one output shows (the web map, the CLI, Markdown, a
  diagram) is made where every output of SDMap gets it, such as shortening
  names in `libs/uml` or the core instead of in one command. Check each
  output for the same content before the change counts as done; what can
  only hold for one of them says why.
- Code, comments, docs and commits are in English.
- Every source file starts with an SPDX header matching its folder (table
  above); files without comment syntax are annotated in `REUSE.toml`.
- A user-visible change adds an entry under `## [Unreleased]` in the
  `CHANGELOG.md` of the project it changes.
- New dependencies need approval and must be MIT, Apache-2.0, BSD or ISC.

## Checking a change

From `tools/`, list the projects your change can break, then check them the
way CI does:

```sh
cd tools
mix sdmap.affected          # list them
mix sdmap.affected --run    # deps.get, format, compile, credo, dialyzer, test in each
```

A project is affected when a changed file lies in it, or when it depends on
an affected project or its tests read an affected project's files. The pull
request still runs the full suite, including the browser tests, the fixture
rebuilds and the petclinic check, which `--run` leaves out.

For a new or changed algorithm, also check its growth: run it on inputs of
size N and 2N and count the function calls (`:erlang.trace_pattern/3` with
`:call_count`). Counts that quadruple are quadratic. Unlike times, counts
hardly depend on the machine.
