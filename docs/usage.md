<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Usage

This page shows how to configure a project and what SDMap writes. Every
command and option is in the [CLI reference](../cli/README.md#commands); the
full configuration format is in the
[specification](../spec/docs/configuration.md).

## Configure a project

In the root folder of the project you want to map, write `sdmap.json`. Paths
in it are relative to that folder, so `target/my-app.jar` below is the JAR
your build produced:

```json
{
  "config_version": "0.1.0",
  "name": "My app",
  "snapshot": "sdmap/snapshot",
  "sources": [
    {"id": "app", "type": "jar", "mode": "refreshed", "options": {"path": "target/my-app.jar"}}
  ],
  "outputs": [{"type": "webmap", "path": "sdmap/map"}]
}
```

### A Maven project

For a project that Maven builds, name its folder instead of single JARs.
Build it first (`mvn package`); SDMap reads the POMs and the artifacts in
the build folders and never runs Maven:

```json
{"id": "shop", "type": "maven", "mode": "refreshed", "options": {"path": "."}}
```

Each module becomes a source of its own in the map, such as
`shop/shop-core`. A module that is not built is shown without its code,
with a warning. The map also shows what each module depends on, directly or through
others, and the licenses of these libraries; for that, SDMap reads POMs
from your local Maven repository
(`~/.m2/repository`), without the network. The map names the Maven profiles of each module and those
that are active by default; add `"profiles": ["prod"]` to the options if
you built the project with `-P prod`. See the
[plugin's README](../plugins/maven/README.md) for the details.

## Run

From the same folder:

```sh
sdmap acquire   # copies the JAR into the snapshot
sdmap build     # writes sdmap/map/index.html; open it in a browser
```

or both in one go with `sdmap run`.

| Command | What it does |
|---|---|
| `sdmap acquire` | Reads the configured sources into the snapshot |
| `sdmap build` | Builds the map and its outputs from the snapshot, offline |
| `sdmap run` | `acquire`, then `build` |
| `sdmap query` | Answers questions about the built map ([below](#query-the-map)) |
| `sdmap map-server` | Keeps the map in memory, so that queries answer at once ([below](#query-the-map)) |
| `sdmap clean` | Removes the outputs, the cache and the snapshot ([below](#clean-up)) |

## Outputs

Each entry in `outputs` writes one output, from the whole map.

| Type | What it writes | Plugin |
|---|---|---|
| `webmap` | An offline web map of nested UML diagrams: `<path>/index.html` | [`webmap`](../plugins/webmap/) |
| `mermaid` | The UML diagrams as [Mermaid](https://mermaid.js.org) text: `<path>/README.md` with every diagram, and one `.mmd` file per diagram in `<path>/diagrams/`; for user interfaces also their flow, screens and interactions | [`mermaid`](../plugins/mermaid/) |
| `json` | The map as one JSON document in the form of the [map schema](../spec/priv/schemas/map.schema.json): `<path>/map.json` | [`json`](../plugins/json/) |

For example, to keep the UML diagrams next to the code, where GitHub and
GitLab draw them, add:

```json
{"type": "mermaid", "path": "docs/uml"}
```

To give other tools the whole map:

```json
{"type": "json", "path": "sdmap/json"}
```

## Analyzers

Analyzers start on their own when they apply: `jar` for a JAR source, then
`spring` if the JAR contains Spring, `flyway` if it bundles Flyway, `jpa` if it has JPA entities,
`html` if it has HTML documents or templates (of any source, such as the `priv/` folder of an OTP application), `ui` after it if there are interactions (where they lead),
`java_io` if its code reads or writes files through `java.io` or `java.nio.file` or reads resources in the classpath,
`java_cli` if it is a command line program written with picocli or Spring Shell (its commands and their options),
`neo4j` if it uses the Neo4j Java driver or Neo4j-OGM,
`reactor` if it uses Reactor's `Mono` or `Flux`,
`grpc_java` if it uses grpc-java, `grpc_spring` if it uses grpc-spring
(`net.devh`), `lognet_grpc` if it uses LogNet's starter, `grpc_fallback`
after them if code calls gRPC stubs whose channel none of them resolves
(it links those calls to the gRPC method in an unknown namespace, which may
reach any service of the map that serves it), and so on. `beam` applies to
an OTP release, read by the connector `otp_release` from the folder that
`mix release` or `rebar3 release` builds (`"options": {"path":
"_build/prod/rel/my_app"}`): its applications, their dependencies, modules
and functions with their calls, and as components the modules with the
behaviour of an OTP process (such as `GenServer`) or one the release
defines; `beam_io` after it if that code reads or writes files through
`File` or `file`, reads environment variables through `System.get_env`
or `os:getenv`, or has a public `main/1`, whose commands of the command
line and their options it finds. The map lists every analyzer
with its version and whether it ran. To keep one from running, or to give it
options, add it to `analyzers`:

```json
"analyzers": [{"type": "spring", "enabled": false}]
```

Dialects are hooks inside the analyzer of their language, such as a
template dialect inside `html`. They run where they apply; `dialects`
gives them options or excludes one, as `analyzers` does:

```json
"dialects": [{"type": "thymeleaf", "enabled": false}]
```

The built-in dialect `thymeleaf` (see [`plugins/thymeleaf`](../plugins/thymeleaf/))
reads link expressions, bindings, fragments, conditions and message keys
of Thymeleaf templates. Where the message bundle is not Spring Boot's
default `messages` and the application is no Spring application, name it:

```json
"dialects": [{"type": "thymeleaf", "options": {"messages": ["messages/messages"]}}]
```

In a Spring application, the built-in dialect `thymeleaf_spring` (see
[`plugins/thymeleaf_spring`](../plugins/thymeleaf_spring/)) joins the
templates with the controllers: a form without action sends to the URL
of its page, a form's object and fields lead to the model's classes, and
message texts come from `spring.messages.basename`. With the `ui`
analyzer, a form's interaction then ends with `ok` or `error` on the
screen that the controller shows next.

The built-in dialect `htmx` (see [`plugins/htmx`](../plugins/htmx/))
reads `hx-get`, `hx-post`, `hx-put`, `hx-patch` and `hx-delete`, also
with the prefix `data-hx-`, as requests of the element, with the event
that triggers them and the `hx-target` and `hx-swap` they update.

The analyzer `js` (see [`plugins/js`](../plugins/js/)) runs after `html`
and reads the JavaScript in event handlers such as `onclick`: a call of a
function of the page, such as `confirmDelete(1)`, becomes an interaction
`script confirmDelete`, and `location.href = '/owners/find'` a request.
It parses the code and never runs it; it does not read the bodies of the
functions or `<script>` elements, which stay diagnostics
`script_not_analyzed`.

## Estimates

Inferencers estimate, after the analyzers, what the sources do not say for
certain. They run only if `inferencers` lists them. `similarity` finds data
structures that hold the same data: Java data classes, database tables, the
nodes and relationships of a graph database and
protobuf messages, also across technologies, by the names and types of
their fields:

```json
"inferencers": [{"type": "similarity"}]
```

Its estimates go into the map apart from the facts, as `inferences`. Each
has a value from 0 to 100, shown as `~ 0.83`: how well the fields of the
two structures match, not a probability. Pairs that facts already join
(such as a JPA entity and its table) get no estimate. The web map lists
both in the panel of a class, a table or a message; so does
`sdmap query similar`:

```sh
sdmap query similar org.example.Customer
sdmap query family org.example.Customer
sdmap diagram structure org.example.Customer --similar > customer.md
```

`query family` shows the groups of structures that hold the same data,
with a matrix of their fields; `diagram structure --similar` puts a
structure and its partners side by side as a Markdown table.

`match` rates how likely two contracts whose address patterns overlap
(a `matches` link, such as a folder that one system writes and another
one watches) meet at run time, from 0 to 100 by fixed rules:

```json
"inferencers": [{"type": "match"}]
```

See [`plugins/similarity`](../plugins/similarity/).

## Bundled modules

If your product bundles modules that are SDMap projects of their own, name
their `map.json` as sources of type `sdmap`: the bundled libraries then
refer to the modules' maps, or contain their elements. See
[`plugins/map_references`](../plugins/map_references/).

To follow an entry of the product into its modules, down to the tables
and services they use, list the module JARs as `jar` sources of one map
instead, or name the Maven project: calls and injections then lead from
one module to the other.

## Cache

The build keeps what it found in a cache, `sdmap/cache` (set another folder
with `"cache"` in `sdmap.json`). As long as the snapshot, the configuration
and SDMap stay the same, the next `sdmap build` or `sdmap run` skips the analysis
of the JARs and only renders the outputs; the result is the same.
`--no-cache` analyzes again in any case.

The cache holds the whole map, unfiltered, so treat it like the snapshot: it
ignores itself in Git (through its own `.gitignore`) and must not be
published.

## Query the map

`sdmap query` answers small questions about the built map from the cache, for
example for coding agents:

```sh
sdmap query entries
sdmap query entries --technology java
sdmap query find Owner
sdmap query links "GET /owners/{id}" --direction in --depth 2
sdmap query similar Owner
sdmap query impact "POST /orders"
sdmap query path "POST /orders" orders.placed
sdmap query aspects unit:org.example.OrderService
```

`entries` lists what the map exposes: HTTP endpoints, channels, jobs. The
public API of code, in Java the public and protected methods of public
classes and on the BEAM the exported functions of an application, is
listed only for a map that exposes none of these, as a library, or when
asked for with `--technology java` or `--technology beam`; `--exported`
keeps the Java packages that the module descriptor exports.

`impact` shows, for a method or a contract (or a class, bean or message
type, for its methods or the operations that carry it), the entries from which it can
be reached (`triggered by`) and what it sets off (`effects`): the tables
it reads and writes, the requests it makes and the messages it sends,
also in the code it calls and on the other side of a request or message
that the map's code receives, indented under the request or message they
lie behind. Both cover the whole map, without the decisions, so they are
complete and quick. For a class, a data type or a table, `impact` adds
where its data meets a human (`shown to users`): the interactions of the
user interface that carry it and the screens and fields that present it.
The answer is Markdown, with technologies as stereotypes (`«sql»`), and
shows only the sections that have items; `--details` adds to each item
the methods it comes through, its id and its key, in double quotes, to
copy into other queries:

```text
## element

- «method» OrderService.place
- source: app

## triggered by

- «kafka» cart.checked-out (no publisher in the map)
- «http» POST /orders

## effects

- read «sql» customers
- publish «kafka» orders.rejected (no listener in the map)
- request «http» POST /payments (no provider in the map)
- write «sql» orders
- publish «kafka» orders.placed
  - write «sql» shipments
```
 `chain` from such an
interaction goes on to the classes it carries.
`path FROM TO` then shows what lies between two elements, such as a
trigger and an effect from `impact`: the effects on the way, the decisions
that must hold, and the branches that leave the way. On a terminal, both
are colored. Neither changes the map or the cache: they read the calls and
the control flow that the map already holds.

Cross-cutting behaviour, such as a servlet filter, a transaction or an
aspect, runs where a method is called without a call in the code.
`chain`, `impact` and `path` pass it as the specification's chain rule
says: before a method or a contract, the code that intercepts it runs,
from the outside in (by stage, then order). What an aspect does after it
goes on to the method (`proceed()`) comes behind what the method does. A
call within one class does not pass a proxy. A call that leaves the application, such as a gRPC
request, passes the client interceptors of the client it goes through
(a gRPC channel, the Spring `RestTemplate`, `RestClient` or
`WebClient` bean whose field the code calls it on, or an OpenFeign
client with its `RequestInterceptor` beans, or the Kafka template with
its producer interceptors), then what intercepts its contract on the way
out; a Kafka or RabbitMQ listener passes what its listener container
factory registers; sequence diagrams and the web map's activities frame it with them.
`aspects ELEMENT` lists what intercepts a method,
contract or class, with stage, phase and pattern, and, for an advice
method or a framework interceptor, where it runs. For an entity class it
lists first its callbacks, such as JPA's `@PrePersist` methods and entity
listeners (also the default listeners and callbacks of `orm.xml`), with
the events they run at. Where code saves, removes or
finds an entity through its life (a Spring Data repository, an
`EntityManager`), `chain`, `impact` and `path` run those callbacks too,
so that what a listener writes counts as an effect; a bulk update or
JDBC runs none. Saving or removing an entity also does so to the
entities its associations cascade to (`cascade = ALL`, `orphanRemoval`):
saving an Order writes its lines' table and runs their callbacks;
loading reads the tables of the associations loaded with the entity
(`EAGER`, the default of `@ManyToOne` and `@OneToOne`). The join and collection tables of its to-many
fields (`@ManyToMany`, `@ElementCollection`) are written with it.
Spring Data JDBC reads and writes the tables of a whole aggregate. Hibernate Envers writes the audit table of the entity
that changes (`orders_AUD`) and `REVINFO`; saving an Order does not
reach the audit tables of other entities. Sequence diagrams and the activities and sequences of
the web map frame such a call with "Callbacks · Order · persist,
update": the callbacks before it, then those after it.

A map may hold several applications that contain the same JAR. The JAR's
code is in the map once and uses the events and tables of each
application. `chain`, `impact` and `path` follow it in the application
the chain is in: from an endpoint of one application they show that
application's listeners and tables, not those of the others. From a
method of the JAR itself they show every application.

Each call reads the map from the cache, which takes seconds for a large
map. For many questions in a row, start the map server once; while it
runs, `sdmap query` and `sdmap diagram` answer in milliseconds, with
the same output:

```sh
sdmap map-server start
sdmap query find Owner
sdmap map-server stop
```

The Bash completion completes elements too: `sdmap query impact OwnerSe`
and a Tab gives `OwnerService`, or lists the names that start with it. It
answers at once while the map server runs, and slowly without it.

See the [CLI reference](../cli/README.md#commands).
[`agents/`](../agents/) has an Agent Skill and an `AGENTS.md` section that
teach coding agents to use it (Apache-2.0, so you can copy them into any
repository).

## Clean up

`sdmap clean` removes the outputs, the cache and the snapshot, so that the
project folder is as before the first run. It removes only what SDMap wrote,
never your sources.
