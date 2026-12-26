<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Order service

A small Spring service to try SDMap on, without a project of your own. It
takes orders over HTTP, reserves stock, charges a payment and publishes Kafka
events. The [quick start](../../README.md#quick-start) runs SDMap in this
folder.

| File | What |
|---|---|
| `sdmap.json` | The configuration: one JAR in, one web map out |
| `order-app.jar` | The built service, a copy of the test fixture [`order-app`](../../plugins/jar/test/fixtures/order-app/), where its sources are |

SDMap writes its snapshot, its cache and the map to `sdmap/`, which Git
ignores here. `sdmap clean` removes them.

After a change to the fixture, copy its JAR here again; CI compares the two.
