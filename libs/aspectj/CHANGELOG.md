<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Changelog

All notable changes to `sdmap_aspectj` are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `SdmapAspectJ.Pointcut.on_class/5` takes the class that declares the
  methods, for those that the class inherits.
- `SdmapAspectJ.Pointcut.returned/3`: whether advice that takes what a
  method returns runs for a method, by the declared types.

- `SdmapAspectJ.Pointcut`: a parser (`parse/1`), printer (`print/1`) and
  matcher (`prepare/2`, `on_class/4`, `match/2`) for AspectJ pointcut
  expressions as Spring AOP reads them: `execution`, `within`,
  `@annotation`, `@within`, `@target`, `bean`, `this`, `target`, `args`,
  `@args`, named pointcuts (resolved by the caller, with cycle detection),
  `&&`, `||`, `!` and their word forms. What only the run decides gives
  `:maybe`, what cannot be decided `{:maybe, reason}` or
  `{:unresolved, reason}`. Expressions are limited to 4096 bytes and 32
  levels.
- `SdmapAspectJ.TypePattern`: AspectJ type patterns with `*`, `..`, `+`,
  arrays, varargs, type arguments, annotations and their values, `!`, `&&`
  and `||`.

### Changed

- Renamed the Mix application `sdm_aspectj` to `sdmap_aspectj` and its modules from
  `SdmAspectj` to `SdmapAspectj`.
