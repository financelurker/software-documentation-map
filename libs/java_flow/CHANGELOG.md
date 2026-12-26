<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_java_flow` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed

- `SdmapJavaFlow.Reaching.parameters/4` also returns the nodes that make
  the call, by method.
- `SdmapJavaFlow.Texts` tells the objects of a field apart by their type:
  `host.getName()` no longer gives what `wrapper.setName("jsp")` sets, if
  no class is both a `Host` and a `Wrapper`.
- `SdmapJavaFlow.Texts` follows texts through any number of callers,
  results and fields instead of five levels, and reads each once. What
  comes around a circle of calls is `{}`. The result of a call that more
  than four methods may answer is unknown: before, `value.getString()`
  gave the texts of all of them.
- `SdmapJavaFlow` follows an object or a lambda 20 callers up instead of
  five.


### Added

- `SdmapJavaFlow.Classes.inherited/2`: the methods with code that a class
  inherits.
- `SdmapJavaFlow.Reaching`: whether a method makes a call on an object that
  it is given always, possibly or never, also in lambdas and in methods
  that it hands the object to; and whether a method can end normally.

- `SdmapJavaFlow.Types`: what the code tells about each type: super types,
  sub-types, annotations with the inherited ones, and declared methods.
- `SdmapJavaFlow.Texts.once/3`: what an analyzer works out once per
  context.
- `SdmapJavaFlow.Texts.sites/3` takes a parsed method and also gives the
  references to a method that are handed the elements of a collection
  (`List.of("a", "b").forEach(jdbc::execute)`), and follows a class that
  callers pass (`load(Order.class)`).
- `SdmapJavaFlow`: an element of a collection has the type that the code
  declares for it (`List<Order>`), also where a method reference gets it
  (`orders.forEach(this::store)`).
- `SdmapJavaFlow.Classes.stored/3`: the fields that a constructor stores a
  parameter in, also through `this(…)` and `super(…)`.
- `SdmapJavaFlow.Texts`: the texts that code passes to a call, through
  branches, lambdas, results, fields, collections, interfaces and callers.
- `SdmapJavaFlow.Texts.placed/5`: what the texts of a call say, each with
  the method that decides it and the line there.
- `SdmapJavaFlow.objects/5`: the objects that a call or a method reference
  is given, of the classes that an analyzer asks for, with the types that
  the code declares where it does not create them.
- `SdmapJavaFlow`: the classes of the objects that code passes to a call or
  returns. Moved from the Spring analyzer, which used it for the events of
  `publishEvent` only, so that every analyzer of Java code can use it.
- `SdmapJavaFlow.Classes`: classes with their super types and methods.
