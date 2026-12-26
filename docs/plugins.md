<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Writing plugins

Connectors, analyzers, inferencers and outputs are plugins behind the
behaviours of the plugin SDK ([`sdk/`](../sdk/)). This page explains what
a plugin has to provide so that other parts of SDMap can use its facts.

## When a plugin fails

Return `{:error, diagnostic}` for a problem you expect, such as a damaged
artifact. If a connector, analyzer, inferencer or output raises, throws or
exits, or a process linked to it crashes, SDMap reports the plugin as
crashed, leaves out its result and goes on. When the plugin ends, SDMap
also ends the processes that are still linked to it.

The process a plugin runs in traps exits, so the crash of a process that
the plugin started does not end it. A plugin that waits for such a process
has to notice its end, as `Task` does; otherwise it waits forever.

To work on several items at the same time, use `SdmapSdk.Parallel` instead
of `Task`. An error then reaches the plugin as if it had done the work
itself, always that of the first item that failed.

## Control flow and activities

The web map draws a method or function as a UML activity: its calls,
decisions, loops, exceptions and the data it reads and writes. Nothing
in the web map depends on a language or framework. An analyzer for any
technology gets activities for its code by providing three things:

1. **`function` elements with the attribute `control_flow`.** It is a
   graph of activity nodes (`initial`, `call`, `decision`, `merge`,
   `throw`, `final`, ...), edges with guards and protected regions, in
   the format of the specification's
   [Control flow](../spec/docs/data-model.md#control-flow) section. Give
   each node the source `line` where the code has one. Keep each
   `return` as a node, with its `value` where the analyzer knows it:
   the web map draws every return as an end of its own. Where a branch
   of a decision has no other step (a loop body that only adds up), give
   it an `update` node naming the local `variables` it changes, so that
   the branch does not vanish into the decision. A function
   without code (abstract, native, generated at run time) has no
   `control_flow`.
   Where the technology writes one step as several nodes (a loop with
   its iterator, an object created one attribute after the other, elements
   that go through a chain of operators) or adds nodes that the source
   does not say, mark them in the attribute
   [`steps`](../spec/docs/data-model.md#steps-of-a-control-flow): the web
   map draws a marked step as one and has no rules of its own for your
   language.
2. **`calls` links** from the function to each function it calls, in
   the order of the code. A `call` node names the called function by the
   same key as the link (`method`), so that the activity can open it.
3. **A `unit` element as the parent of each function**, such as a class
   or module. The web map opens the activities of its functions from its
   box.

List `"function"` and `"calls"` in the analyzer's `provides/0`.

What the web map then shows:

- **Every function with a control flow** of a unit that no component
  represents: select it in its unit's box and choose **Show activity** in
  the panel. The activity opens beside the box. Zoomed in, a call opens
  the activity of the function it calls, as deep as the map has code.
  The address keeps the open activity (`&activity=open`).
- **Behaviours of components.** A component that represents code (a
  `represents` link from the component to the unit, such as a Spring bean
  to its class) shows a box per behaviour: the functions that serve its
  contracts and its public operations. Each box draws its activity
  without a click. A plugin that maps a framework's components (such as
  a process of an OTP behaviour) gets these boxes by adding the
  component and the `represents` link; the web map needs no change.

Synthetic functions (attribute `access` with `synthetic`, such as the body
of a Java lambda or of an anonymous Elixir function) open from the
function that creates them, not on their own.

The `jar` analyzer (Java bytecode) and the `beam` analyzer (Erlang and
Elixir releases) provide all three.

To check the result, build the map with only your analyzer and open the
web map: the panel of a function with a control flow offers **Show
activity**. The JSON output shows the `control_flow` attribute as the
analyzer wrote it.
