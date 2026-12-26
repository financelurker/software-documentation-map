<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_reach` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapReach.Concurrent` tells which code of a method runs beside the rest and
  until when.

### Fixed

- A call on what a container holds that the code makes in sight reaches
  only the methods of these objects (`objects` of a `create` node), and a
  method reference on a known object (`port::run`) is a call on it.
- A dispatched call on the second parameter of a lambda
  (`first.thenCombine(second, (a, b) -> b.run())`) no longer runs on what
  the first one is: a parameter is what the node of the lambda names as
  `receives`.

### Added

- `SdmapReach.Passing` also decides by the class of the object, for links
  that hold only for the objects of some classes (`scope.objects`).
  `entered/1` does so for a method that a contract enters.
- `SdmapReach.Passing`: on which object each call is made, and so whether it
  passes the code that a proxy puts round the called method.
  `SdmapReach.CallTargets.object/2` has it for every reader of a map.
- `SdmapReach.Order.behind/1`: what a method calls behind the last place
  where it goes on to what it intercepts.
- `SdmapReach.Order.place/2` and `proceeds/1`: where a node runs, and where
  a method goes on to what it intercepts. `in_order/3` places a node among
  the steps, and no other step at it.
- `SdmapReach.CallTargets` holds what the dispatched calls of a map run,
  found once for every reader. It has keys and ids instead of elements, so
  that it stays small when it is stored or copied. `methods/2` gives the
  methods that each call reaches.
- `SdmapReach.Entries.calls/3` gives the links of entries the attribute
  `calls`: what the methods behind the entry call on the objects that this
  code makes, hands over and stores in fields, or that the `beans` of the
  entry name.
- `SdmapReach.Entries.by_method/3` and `behind/3` give the calls behind a
  method that runs for entries alone, for readers that show methods.
- A dispatched call on an object from a static field, from a field of
  another object of a known class, from a collection in a field (`objects`
  of a field), or that a called method only hands back
  (`requirePort(new PortA())`) runs the method of the class of that object.
- A dispatched call on an object of a known class that the method does not
  create itself (`class` of a value in `objects`) runs the method of that
  class.
- `SdmapReach.Order` places a lambda at the node it names as `runs`.
- `SdmapReach.Order`: where a step of a method stands in its code, as the
  specification's "The order within a method" says (`in_order/3`,
  `calls_to/2`), for every reader that lists what a method does. It was
  in the core (`SdmapCore.Query.Flow`), which libraries cannot use.
- `SdmapReach.serving/2` gives the steps of code that serve the entry of a
  chain; `t:home/0` holds the calls behind it, and `application/1` its application.

- `SdmapReach.Dispatch` narrows a call on a parameter of a private method
  to what all its callers pass, one on a field that a constructor fills
  (`new Logged(new PortA())`) to what the code creates the object with, and
  one on an element of `List.of(…)`, `Set.of(…)` or `Optional.of(…)`
  (`objects` of a call) to what these are given, where the map shows all such places.
- `SdmapReach.Dispatch` narrows a call on an object that the code makes in
  sight to its class: `Port port = new PortA(); port.run()`, also through a
  branch, a method that returns the object (a factory), or a private or
  final field without annotations. Before, such a call reached every class
  that implements the interface.
- `SdmapReach.homes/2`, `home/2`, `behind/4`, `own/3` and `others/2`:
  rule 9 of the specification's "Following a chain" for the readers that
  follow one. An artifact that several applications contain has a link
  to the contract of each where it uses what each has for itself;
  `homes/2` gives these applications, `home/2` and `behind/4` the one a
  chain is in at its start and behind a contract, `own/3` the steps of
  code that a chain in an application follows, and `others/2` the
  applications a chain backwards is not in.
- `SdmapReach.Dispatch.certain/2`: the methods that the calls on `this`
  of a method reach for sure, where each `exposes`, `listens` and
  `handles` link of the method names the `beans` it is called on and no
  call of the map leads to it. The method then runs once for each bean,
  and a call on `this` runs the method of each of their classes.
- `SdmapReach.Dispatch` lets a bean that represents several classes run
  the methods of each of them: where a call may be made on one of them
  (a bean of the injection point, the receiver or a class below it), the
  others count too. A call on the bean of a Spring Data repository so
  reaches the code of its fragments, which do not implement the
  repository interface.
- `SdmapReach.Dispatch` follows two more objects: a reference to a method
  of the object it is called on (`Port::run`) runs on what the call that
  gets the reference is made on, and a parameter of a lambda's body is a
  value that the lambda captures or what the call that gets the lambda is
  made on.
- `SdmapReach.Dispatch`, moved from `sdmap_uml` (`SdmapUml.Dispatch`, and
  `implementations/2` from `SdmapUml.Sequence`) so that the query follows
  a dispatched call to the same methods as the outputs that draw the
  code: `index/3`, `targets/5`, `variants/1`, `class_name/2` and
  `implementations/2` as before.
- `SdmapReach.Dispatch.reached/2`: for each dispatched call of a method,
  the methods that the places making it reach together; and
  `followed/4`: the methods to follow for a `calls` link, given that.

- `stub_address/3`: the gRPC method that a call of a stub method makes,
  used by `SdmapUml.Requests` and the core's abstract chain alike.
- `SdmapReach`, moved from the core (`SdmapCore.Query.Reach`) so that outputs
  follow a call to its handler by the same rules as the query: `from/2`,
  `to/2`, `ends?/2` and `contract_id/1` as before, `offerers/2` for the
  code that offers a contract, and `access/2` for a map given as lists.

### Changed

- `SdmapReach.Dispatch.index/3` finds the targets of each dispatched call,
  once for all calls that ask the same. The time for `targets/5`,
  `reached/2` and `variants/1` no longer grows with callers times
  implementations. The results are the same.
- A call on a private or final field that the code sets from itself
  (`state = state.next()`) runs only for the classes that get there, not
  for each class of its type.
- Plain values are recognized by the marks of the control flow, no longer by
  the names of Java types. A map of an earlier version may show more
  possible targets of a call until it is built again.
- `SdmapReach.stub_address/3` finds the stubs of any technology and returns
  the technology with the address (`{"grpc", "shop.v1.Pricing/GetQuote"}`).
- `SdmapReach.Dispatch` tells the body of a lambda by its `access`
  (`synthetic`), no longer by its name in Java.
- Renamed the Mix application `sdm_reach` to `sdmap_reach` and its modules from
  `SdmReach` to `SdmapReach`.
