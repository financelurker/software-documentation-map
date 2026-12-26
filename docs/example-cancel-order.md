<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# One change, three views

A developer asks a coding agent to let customers cancel orders in a small
order service. This is how the agent, the reviewer and the CI pipeline see
that change in the same map. The service is the
[`order-app`](../plugins/jar/test/fixtures/order-app/) test fixture, the change
is [`order-app-cancel`](../plugins/jar/test/fixtures/order-app-cancel/); every
output below is real SDMap output.

## The agent knows the effects before it writes code

Which endpoints and topics does the service have, including the services
it calls?

```console
$ sdmap query entries | cut -f2
kafka - cart.checked-out
kafka - orders.placed
kafka - orders.rejected
http orders POST /orders
http payments POST /payments
```

What does placing an order set off, across tables, topics and other
services?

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

So a cancellation has more to undo than the row in `orders`: the reserved
`inventory`, the payment and the shipment. The agent reads this from the
map in a few hundred bytes instead of opening every class on the way.

## The reviewer sees what was built

The web map of the change, from the whole service down to the new method.
The service now has two HTTP entries and three emitted events:

![The order service as a component, with its HTTP API, events, database and configuration](images/example-map-overview.c989537f.png)

Zoomed into `OrderController`: `cancel` writes `audit_log` and `orders` and
publishes `orders.cancelled`, but touches neither `inventory` nor
`payments`. The gap is visible without reading the diff.

![OrderController with place and cancel, their triggers and their effects](images/example-map-detail.e2a4cc4e.png)

## The pipeline checks every change

A CI step compares the entry points of the change with an approved list and
fails on anything new:

```console
$ sdmap run
$ sdmap query entries --format json | jq -r '.results[].element.name' > entries.txt
$ diff approved-entries.txt entries.txt
1a2
> orders.cancelled
4a6
> POST /orders/{id}/cancel
$ echo $?
1
```

For the details, the same step prints the impact of each new entry point:

```console
$ sdmap query impact 'POST /orders/{id}/cancel'
## element

- «http» POST /orders/{id}/cancel
- source: order

## effects

- write «sql» audit_log
- write «sql» orders
- publish «kafka» orders.cancelled (no listener in the map)
```

Nobody listens to `orders.cancelled` yet: a finding for the review, before
the change ships.
