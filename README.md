<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SDMap

**See what every endpoint of your application sets off: the tables, messages
and services behind it.** SDMap reads the application you built, without
running it, and draws a map you can zoom into and query. It works offline, and
the same input always gives the same answer.

[Quick start](#quick-start) · [What you can ask](#what-you-can-ask-today) ·
[For coding agents](agents/) · [Documentation](#documentation) · Live map
(coming with the first release)

![Zooming into the web map of an order service: from the service to OrderController, to its method place, to the steps of that method, and into one of those steps](docs/images/web-map-zoom.f84fda4c.gif)

<sub>The web map of a small order service, zoomed from the whole service into one step of one method. Every call opens the same way, as deep as the code goes. Real SDMap output.</sub>

## One question, one answer

What does placing an order set off?

```console
$ sdmap query impact 'POST /orders'
## element

- «http» POST /orders
- source: order

## effects

- write «sql» audit_log
- read «sql» customers
- publish «kafka» orders.rejected (no listener in the map)
- read «sql» inventory
- write «sql» inventory
- request «http» POST /payments (no provider in the map)
- write «sql» orders
- publish «kafka» orders.placed
  - write «sql» shipments (asynchronous)
```

The last line is behind a Kafka topic, in another class that nobody calls
directly. A person sees it in the map, a coding agent gets it in a few hundred
bytes, and a CI step can check it.

> **Early development.** SDMap has no release yet. The configuration, the
> map schema and the commands still change without notice. Try it, but do
> not build on it yet.

## Quick start

You need Docker or Podman. The repository contains the order service from
above, so you see a map before you set up your own project:

```sh
git clone https://github.com/financelurker/sdmap.git
cd sdmap
docker build -t sdmap .

cd examples/order-service
docker run --rm -v "$PWD":/work sdmap run
```

Open `sdmap/map/index.html` in a browser and zoom in. Then ask the map:

```sh
docker run --rm -v "$PWD":/work sdmap query impact 'POST /orders'
```

<details>
<summary><b>Map your own application</b></summary>

Build your project, then write `sdmap.json` in its root folder with the path
of the JAR:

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

Run the same `docker run` command there. For SELinux, Maven projects with
several modules, or SDMap without a container, see
[Installation](docs/installation.md) and [Usage](docs/usage.md).

</details>

## What you can ask today

| Question | Where you find the answer |
|---|---|
| What does this endpoint set off? | `sdmap query impact 'POST /orders'` |
| Which endpoints and listeners reach this table? | `sdmap query impact inventory` |
| Which decisions lie on the way there? | `sdmap query path 'POST /orders' shipments` |
| What does the application offer, and what does it need? | `sdmap query entries`, web map |
| Which transactions, security rules and filters run around a call? | `sdmap query aspects 'POST /orders'`, web map |
| In which order does it all happen? | `sdmap diagram sequence 'POST /orders'`, web map |
| Which modules and libraries are inside, under which licenses? | web map of a Maven project |

**What SDMap reads**

| Area | Supported today |
|---|---|
| Applications | Java archives (JAR, WAR, EAR), Maven projects with several modules, Elixir and Erlang releases |
| Spring | Web, HTTP clients, events, security, AOP, Spring Data |
| Data | JPA, Hibernate, JDBC, Querydsl, Flyway, Neo4j |
| Messages and calls | Kafka, RabbitMQ, JMS, gRPC |
| User interfaces | Server-rendered pages with Thymeleaf and htmx |

Java with Spring is covered best. The map comes out as a web map, Mermaid
diagrams or JSON.

## When to use SDMap

SDMap does not replace your tools. It answers the question they leave open.

- **grep** finds a name. It does not know that a Kafka topic connects two
  classes that never mention each other.
- **Your IDE** shows who calls a method, while you write it. SDMap goes on
  where the call leaves the code: into a table, a topic or another service.
- **A coding agent** reads files and draws conclusions, and may draw others
  next time. SDMap gives it facts to start from, and gives you the same
  facts to check its work.

SDMap reads what you built. For a change you have not compiled yet, use the
other three.

## One change, three views

An agent adds `POST /orders/{id}/cancel` to the order service. The same map
serves everyone involved:

- **The agent asks first.** `impact 'POST /orders'` shows that an order also
  reserves `inventory`, charges a payment and creates a shipment. A
  cancellation has to undo more than one row.
- **The reviewer sees the gap.** In the map, `cancel` writes `orders` and
  `audit_log`, but touches neither `inventory` nor `payments`.
- **The pipeline checks it.** A CI step compares the entry points with an
  approved list and stops at the new endpoint.

![OrderController with the methods place and cancel, their triggers and their effects](docs/images/example-map-detail.e2a4cc4e.png)

[Read the whole example](docs/example-cancel-order.md), with every command and
its output.

## Roadmap

SDMap maps what you built. The goal is to follow a release all the way, from
the requirement to the running system. None of the following works yet, and it
is a direction, not a promise.

| View | The question it will answer |
|---|---|
| **Origin** | Why does this code exist? Requirements, tickets, Git history and tests, linked to the code |
| **Change** | What does this pull request change? The difference between two maps, and rules that a CI step checks, such as "no controller writes to a table directly" |
| **Deployment** | What runs where, and how does it get there? Services, stages and the pipeline between them, from sources such as Kubernetes, Helm, Compose and CI definitions |
| **Environment** | What does this stage really look like? The configuration in effect, the addresses behind it, and what is missing or differs from other stages. Secrets are never shown |
| **Runtime** | Which way did this request take? Follow it through the map, live or replayed from a recording, with data from Splunk, Elastic or OpenTelemetry. Also: which code never runs, and which calls did the map not know? |
| **Security** | Is it safe to ship? Known vulnerabilities (CVE) and license rules, from a local database |
| **Across teams** | Who else does this affect? Queries that go on into the maps of libraries and other systems, across projects and organizations |

You will reach these views through more doors, too: live maps of each release
in the browser, a web app on the local map server, and an MCP server for
agents. More languages and frameworks will follow.

## Documentation

| I want to … | Read |
|---|---|
| install SDMap | [Installation](docs/installation.md) |
| configure a project and query its map | [Usage](docs/usage.md) |
| look up a command | [CLI reference](cli/README.md) |
| teach my coding agent to use SDMap | [Agent Skill](agents/) |
| understand the data model | [Specification](spec/docs/README.md) |
| write a plugin | [Writing plugins](docs/plugins.md) |
| work on SDMap itself | [Contributing](CONTRIBUTING.md) |

## License

SDMap is licensed under [AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt), or under
a commercial license from the copyright holder. The plugin SDK is under
Apache-2.0, the specification under Apache-2.0 and CC-BY-4.0. **What SDMap
generates belongs to you.** [Details](docs/licensing.md)

SDMap stands for **Software Documentation Map**. The name belongs to the
project owner.
