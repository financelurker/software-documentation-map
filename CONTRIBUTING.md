<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Contributing

Thank you for your interest in Software Documentation Map.

**External contributions are not accepted yet.** SDMap is dual licensed, so
every contribution needs a signed Contributor License Agreement (CLA) that
allows commercial relicensing. The CLA process is not set up yet. Until it is,
please open an issue instead of a pull request.

## Conventions

- One topic per branch and pull request. Branch names start with `feat/`,
  `fix/`, `chore/`, `docs/` or `refactor/`.
- Code, comments, docs and commit messages are in English.
- Every source file starts with an SPDX header that matches its folder (see
  the table in [Repository layout](#repository-layout)). Files without comment
  syntax, such as JSON, get their license from an annotation in
  [`REUSE.toml`](REUSE.toml) instead.
- Third-party files copied into the repository go into a folder named
  `vendor/`, keep their license and notices, and are annotated in
  `REUSE.toml`. Their license must be on the same allowlist as dependencies.
- Every user-visible change adds an entry under `## [Unreleased]` in the
  changelog of the affected package.
- New dependencies must use MIT, Apache-2.0, BSD or ISC licenses and need the
  maintainer's approval.

## Repository layout

This repository holds several Mix projects. Each has its own `mix.exs`,
lockfile, license and changelog, and is released on its own.

| Folder | Package | Contents | License |
|---|---|---|---|
| [`spec/`](spec/) | `sdmap_spec` | Open specification: data model, snapshot and configuration ([docs](spec/docs/README.md)) | Apache-2.0 (schemas, code), CC-BY-4.0 (text) |
| [`sdk/`](sdk/) | `sdmap_sdk` | Plugin SDK and behaviours | Apache-2.0 |
| [`core/`](core/) | `sdmap_core` | Builds the map from a snapshot | AGPL-3.0-only |
| [`cli/`](cli/) | `sdmap_cli` | Command line interface | AGPL-3.0-only |
| [`libs/java_archive/`](libs/java_archive/) | `sdmap_java_archive` | Readers for JARs and class files, shared by plugins | AGPL-3.0-only |
| [`libs/java_flow/`](libs/java_flow/) | `sdmap_java_flow` | Where a value in Java code comes from: fields, collections, lambdas and callers, shared by plugins | AGPL-3.0-only |
| [`libs/files/`](libs/files/) | `sdmap_files` | Files and classpath resources as contracts, shared by plugins | AGPL-3.0-only |
| [`libs/protobuf_wire/`](libs/protobuf_wire/) | `sdmap_protobuf_wire` | Reader of the Protocol Buffers wire format and of file descriptors, shared by plugins | AGPL-3.0-only |
| [`libs/beam/`](libs/beam/) | `sdmap_beam` | Reader of BEAM files and of Erlang terms written as text, shared by plugins | AGPL-3.0-only |
| [`libs/aspectj/`](libs/aspectj/) | `sdmap_aspectj` | Parser and matcher of AspectJ pointcut expressions, shared by plugins | AGPL-3.0-only |
| [`libs/sql/`](libs/sql/) | `sdmap_sql` | Reader of SQL schema files and migrations, shared by plugins | AGPL-3.0-only |
| [`libs/cypher/`](libs/cypher/) | `sdmap_cypher` | Reader of Cypher queries: the labels, relationship types and procedures they use | AGPL-3.0-only |
| [`libs/html/`](libs/html/) | `sdmap_html` | Tolerant HTML parser with source positions and limits, shared by plugins | AGPL-3.0-only |
| [`libs/xml/`](libs/xml/) | `sdmap_xml` | Reader of untrusted XML documents into a tree (no entities, no external DTDs, limits), shared by plugins | AGPL-3.0-only |
| [`libs/maven/`](libs/maven/) | `sdmap_maven` | Reader of Maven POMs and of the modules, parents, properties, profiles and dependencies (resolved as Maven does it) of a project (never runs Maven), shared by plugins | AGPL-3.0-only |
| [`libs/spel/`](libs/spel/) | `sdmap_spel` | Parser of the Spring Expression Language with source positions and limits (parses, never evaluates), shared by plugins | AGPL-3.0-only |
| [`libs/js/`](libs/js/) | `sdmap_js` | Parser of JavaScript expressions and statement lists, as in event handler attributes, with source positions and limits (parses, never evaluates), shared by plugins | AGPL-3.0-only |
| [`libs/spring_config/`](libs/spring_config/) | `sdmap_spring_config` | Readers of Spring configuration files and values, shared by plugins | AGPL-3.0-only |
| [`libs/reach/`](libs/reach/) | `sdmap_reach` | Where a chain goes on from a contract and the code that offers it, shared by the query and outputs | AGPL-3.0-only |
| [`libs/uml/`](libs/uml/) | `sdmap_uml` | UML diagrams of a map and their Mermaid text, shared by outputs | AGPL-3.0-only |
| [`plugins/jar/`](plugins/jar/) | `sdmap_jar` | Connector and analyzer for Java JARs | AGPL-3.0-only |
| [`plugins/spring/`](plugins/spring/) | `sdmap_spring` | Analyzer for Spring (Boot) applications | AGPL-3.0-only |
| [`plugins/flyway/`](plugins/flyway/) | `sdmap_flyway` | Analyzer for Flyway database migrations | AGPL-3.0-only |
| [`plugins/html/`](plugins/html/) | `sdmap_html_analyzer` | Analyzer for HTML documents and templates: screens, forms, links, buttons and the requests they send; hosts the dialects of HTML | AGPL-3.0-only |
| [`plugins/thymeleaf/`](plugins/thymeleaf/) | `sdmap_thymeleaf` | Dialect `thymeleaf` of the HTML analyzer: link expressions, bindings, fragments (shared areas such as a layout's navigation), conditions and message keys | AGPL-3.0-only |
| [`plugins/thymeleaf_spring/`](plugins/thymeleaf_spring/) | `sdmap_thymeleaf_spring` | Dialect `thymeleaf_spring` of the HTML analyzer: joins Thymeleaf templates with Spring MVC controllers (the page's URL, model classes and fields a form carries and shows, validation errors, message texts) | AGPL-3.0-only |
| [`plugins/htmx/`](plugins/htmx/) | `sdmap_htmx` | Dialect `htmx` of the HTML analyzer: the requests `hx-get`, `hx-post`, `hx-put`, `hx-patch` and `hx-delete` send, with their trigger, target and swap | AGPL-3.0-only |
| [`plugins/js/`](plugins/js/) | `sdmap_js_analyzer` | Analyzer for JavaScript in HTML event handlers: the functions a handler calls and the pages it navigates to (parses, never runs scripts) | AGPL-3.0-only |
| [`plugins/ui/`](plugins/ui/) | `sdmap_ui` | Analyzer for the flow of user interfaces of every technology: where interactions lead, and requests that no code serves | AGPL-3.0-only |
| [`plugins/jpa/`](plugins/jpa/) | `sdmap_jpa` | Analyzer for JPA entities and the tables they map | AGPL-3.0-only |
| [`plugins/java_io/`](plugins/java_io/) | `sdmap_java_io` | Analyzer for the files and classpath resources that Java code reads and writes (`java.io`, `java.nio.file`, `Class.getResource`) | AGPL-3.0-only |
| [`plugins/neo4j/`](plugins/neo4j/) | `sdmap_neo4j` | Analyzer for the nodes, relationships and procedures of Neo4j that Java code uses through the Neo4j Java driver and Neo4j-OGM | AGPL-3.0-only |
| [`plugins/reactor/`](plugins/reactor/) | `sdmap_reactor` | Analyzer for the chains of operators that Java code writes with Reactor's `Mono` and `Flux` | AGPL-3.0-only |
| [`plugins/grpc_java/`](plugins/grpc_java/) | `sdmap_grpc_java` | Analyzer for gRPC services and clients in Java code (grpc-java) | AGPL-3.0-only |
| [`plugins/grpc_spring/`](plugins/grpc_spring/) | `sdmap_grpc_spring` | Analyzer for gRPC services and clients of grpc-spring (`net.devh`) | AGPL-3.0-only |
| [`plugins/lognet_grpc/`](plugins/lognet_grpc/) | `sdmap_lognet_grpc` | Analyzer for gRPC services of LogNet's grpc-spring-boot-starter | AGPL-3.0-only |
| [`plugins/beam/`](plugins/beam/) | `sdmap_beam_analyzer` | Connector and analyzer for OTP releases (Elixir and Erlang) | AGPL-3.0-only |
| [`plugins/beam_io/`](plugins/beam_io/) | `sdmap_beam_io` | Analyzer for the files that Elixir and Erlang code reads and writes, the environment variables it reads, and the commands and options of its command line | AGPL-3.0-only |
| [`plugins/maven/`](plugins/maven/) | `sdmap_maven_analyzer` | Connector and analyzer for Maven projects: the built artifact of every module, its dependencies with their licenses, and the profiles | AGPL-3.0-only |
| [`plugins/webmap/`](plugins/webmap/) | `sdmap_webmap` | Offline web map output | AGPL-3.0-only |
| [`plugins/mermaid/`](plugins/mermaid/) | `sdmap_mermaid` | UML diagrams and user interfaces as Mermaid text and Markdown | AGPL-3.0-only |
| [`plugins/json/`](plugins/json/) | `sdmap_json` | The map as one JSON document | AGPL-3.0-only |
| [`plugins/similarity/`](plugins/similarity/) | `sdmap_similarity` | Inferencers that estimate which data structures hold the same data, and how likely matching contracts meet | AGPL-3.0-only |
| [`plugins/map_references/`](plugins/map_references/) | `sdmap` | References to the maps of bundled modules | AGPL-3.0-only |
| [`agents/`](agents/) | not published | Agent Skill and `AGENTS.md` section for coding agents | Apache-2.0 |
| [`tools/`](tools/) | not published | Repository checks used by CI | AGPL-3.0-only |

Dependencies point one way: `spec <- sdk <- core <- cli`. Libraries in
`libs/` hold code that several plugins share and depend only on
`spec`, `sdk` and other libraries, without cycles. Plugins depend on `spec`, `sdk` and libraries, never on
each other or on the core. The CLI also depends on the built-in plugins,
which it bundles. CI enforces this, the license of every file, and the licenses of
all dependencies and vendored files.

## Development

Install the versions in [`.tool-versions`](.tool-versions) (for example with
`asdf` or `mise`), or use the build stage of the [`Dockerfile`](Dockerfile),
which has them (`docker build --target build -t sdmap-dev .`, then mount the
whole repository, for example
`docker run --rm -it -v "$PWD":/src -w /src/core sdmap-dev mix test`). Work
inside a project folder:

```sh
cd core
mix deps.get
mix test
```

Each project runs `mix format --check-formatted`, `mix credo --strict`,
`mix dialyzer` and `mix test` in CI. The repository checks run from `tools/`:

```sh
cd tools
mix sdmap.check.spdx && mix sdmap.check.deps && mix sdmap.check.licenses
```

Sibling projects are path dependencies during development. Publishing a
package to Hex requires `SDMAP_HEX=1`, which resolves siblings from Hex instead.

## Checking a change

The repository holds many Mix projects. Before pushing, check the projects
a change can break: those it touches, those that depend on them, and those
whose tests read their files. From `tools/`:

```sh
mix sdmap.affected          # list the affected projects
mix sdmap.affected --run    # check them the way CI does
```

The pull request runs the full suite, including the browser tests, the
fixture rebuilds and the petclinic check. The `CI passed` check sums up all
jobs.
