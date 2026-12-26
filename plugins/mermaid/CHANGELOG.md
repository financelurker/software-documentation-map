<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_mermaid` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- User interfaces show the validation errors of an object as a whole
  beside its fields, as `errors (all)` or `errors (global)`.
- The UI pages show the hints of an offer after its address, such as
  `GET /owners/1/visits (on click, target #visits, swap outerHTML)`, and
  an interaction `script …` without requests as served by a script in
  the browser.
- User interfaces: an "Information:" list per screen and shared area and
  the classes and fields beside each element (shows, edits, errors), a
  column "Carries" in the table of interactions, and the feedback of an
  outcome ("feedback: validation from the backend").
- Sequence diagrams frame a call that reads or writes through the life of
  entity objects with its JPA callbacks ("Callbacks · Order · persist,
  update"), inside the frames of what intercepts the call.

- User interfaces: per group of screens (the folder of their keys) the
  flow as a Mermaid `stateDiagram-v2`, with shared areas drawn once, then
  each screen and shared area with its structure, offered interactions and
  diagnostics (⚠), and a table of the interactions with their requests,
  the code serving them and their outcomes (see `sdmap_uml`'s
  `SdmapUml.Ui`).

- Sequence diagrams frame the calls that cross-cutting behaviour
  intercepts, from the outside in by stage, with advice code as messages
  inside its frame.

### Changed

- Sequence diagrams show for a call through an interface only the methods
  that it can reach, as `sdmap query impact` and the web map do, instead of
  every implementation. The labels of narrow frames show no garbage.
- A sequence diagram names the lifeline of a contract with its technology
  behind the name, such as `GET /api/owners (http)` and
  `OrderPlaced (spring_event)`, so that a class and the event of its name
  differ.
- Renamed the Mix application `sdm_mermaid` to `sdmap_mermaid` and its modules from
  `SdmMermaid` to `SdmapMermaid`.

- Edges of kind `:event` (events inside one artifact) are drawn as
  dependencies (`..>`) labelled "event <name>".

- The channels of a map are in the package Events and the interface
  Events API instead of Other (see `sdmap_uml`). Mermaid has no named
  compartments, so each channel of the Events API names its compartment
  as a property: `«kafka» orders {publish}`.

- Attributes show their stereotypes, as operations do, such as
  `«system property» user.home` in the Environment interface (see
  `sdmap_uml`).

- Sequence diagrams label messages with parameter names and result, such
  as `findById(id: long): Optional<Owner>`.

- A sequence diagram shows a call of an extension point (an interface
  method, or a method that other methods in the map override) as an
  `alt` fragment named after the called method, also with only one
  implementation, and says so when the map has none (see `sdmap_uml`).
- Diagrams follow the specification's contracts (see `sdmap_uml`): the HTTP
  API lists each operation once by its canonical address (`/api/owners`
  and `/api/owners/` are one), and the edge to the Jobs class leads from
  the code that handles a schedule (`handle`).

### Fixed

- Sequence diagrams: a call passes a proxy if it is made on an injected
  object, also in the same class (`self.save()`), and not on `this` or
  on an object made with `new`, also where a super class or an inner
  class makes the call. Code that some calls pass and others do not is
  marked as possible.
- The sequence diagrams show an event or a request of a method where its
  code has it, among the method's calls, not behind all of them in the
  order of the names.

- The structure diagrams show the event of each application where several
  applications of a map have an event of one class, and at a behaviour of
  one application only what code of a shared JAR uses of that application.

- The output no longer fails (`output_crashed`, "key :method not found")
  on a map in which a lambda implements an interface method of the
  application and calls another one. A sequence diagram shows such a
  lambda as one alternative of the call, with the calls it makes (see
  `sdmap_uml`).

### Added

- A sequence diagram per public Java API method only for a map that
  exposes no endpoints, channels or jobs, as a library.
- Diagrams per view of the map (by default, for a Spring application,
  `augmented` with beans framed by stereotype, and `code`), in
  `diagrams/<view>/` when there are several; option `views` selects them.
- A Mermaid `sequenceDiagram` for each entry point of the map (the method of
  an HTTP endpoint or a scheduled job), with the option `sequence_depth`
  (1 to 20, default 1) for how many levels of calls it shows.

- The flowchart of a component shows its interfaces as circles,
  "provides HTTP API (n)" or "requires Database (n)", linked to the node that
  holds their content.

- Output `mermaid`: the UML diagrams of the map as a `README.md` with one
  Mermaid block per diagram and one `.mmd` file per diagram.

### Changed

- Plain getters and setters are no longer listed as operations; the field
  they read or write carries `{get}`, `{set}` or `{get; set}`.

- In the view `augmented`, a bean lists the contracts its class realizes
  (endpoints, jobs) and its public operations.
- Packages and folders nest, as in `sdmap_uml`: a package with sub-packages is a
  flowchart of them and its classes, each class with a class diagram of its
  own.
