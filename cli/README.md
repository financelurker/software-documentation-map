<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# SDMap command line interface (`sdmap_cli`)

The `sdmap` command line tool.

Status: early development. Packaged as a Mix release with its own Erlang
runtime: `bin/sdmap` in the release is the command line tool.

## Build

Build from a full clone of the repository: `core/`, `libs/` and `plugins/…` next to
this folder are path dependencies, so `cli/` alone does not build.

```sh
cd cli
mix local.hex --force            # once per machine; Mix needs Hex
MIX_ENV=prod mix deps.get
MIX_ENV=prod mix release         # writes _build/prod/rel/sdmap, run bin/sdmap in it
```

Both Mix commands need `MIX_ENV=prod`; without it the second one checks the
`dev` environment instead.

Alternatively, build the container image from the repository root (see the
[`Dockerfile`](../Dockerfile)); Alpine is the default base, and
`--build-arg BASE=debian` selects Debian:

```sh
docker build -t sdmap .
docker run --rm -v "$PWD":/work sdmap build
```

On hosts with SELinux enforcing, mount the folder with `:Z`
(`-v "$PWD":/work:Z`); otherwise reading `sdmap.json` fails with "permission
denied".

## Commands

`sdmap help` prints this overview, as wide as the terminal:

```text
sdmap builds a map of a software release from its sources.

Usage: sdmap <command> [options]

Build the map
  acquire      Read the configured sources into the snapshot
  build        Build the map and its outputs from the snapshot, offline
  run          Acquire, then build
  clean        Remove the outputs, the map cache and the snapshot

Use the map
  query        Query the built map: find, links, chain, impact, path and more
  diagram      Print Mermaid sequence diagrams and data structures
  map-server   Keep the map in memory, so that query and diagram answer at once

Check and maintain
  diagnose     Measure how smoothly the UML view of the web map runs
  update       Update sdmap (only in the shell function of cli/shell/sdmap.sh)
  version      Print the version
  help         Print this help, or the help of one command

Exit codes
  0   Done; warnings may have been printed
  1   Done, but with errors; the rest was still processed
  2   Nothing was done: wrong usage, invalid configuration, missing snapshot
  3   map-server status: the map server does not run

Most commands read sdmap.json in the current directory; --config FILE picks
another. Run sdmap help <command> for its usage and options.
```

`sdmap help COMMAND` or `sdmap COMMAND --help` prints the usage, description and
options of one command. In a terminal the help is colored, unless `NO_COLOR`
is set or `TERM` is `dumb`; without a terminal it is plain text, 80 columns
wide or as wide as `COLUMNS`. A usage error prints the error, the usage of the
command and where to find its help.

The configuration defaults to `sdmap.json` in the current directory; its
format is described in the specification's
[configuration.md](../spec/docs/configuration.md).

`run` does acquire and then build, as two separate steps: the build still
reads only the snapshot. If acquire does nothing (exit code 2), the build
does not run. If single sources fail, the build runs with their previous
snapshot entries and the errors are reported. `run` exits with the higher
exit code of the two steps.

`acquire`, `build` and `run` write each step as a line on standard error,
as `cargo` does; standard output stays empty. Each warning or error is
printed as soon as it is known, for example when the analyzer that found it
is done:

```text
    Acquired 1 source in 0.2 s

warning[unknown_naming_strategy] the naming strategy PhysicalNamingStrategySnakeCaseImpl is not known; table names follow the next source

    Analyzed 6 analyzers in 1.5 s
       Built map Spring PetClinic, 495 elements, 362 links in 0.1 s
       Wrote sdmap/map, sdmap/mermaid, sdmap/json in 0.5 s

    Finished in 2.7 s, 1 warning
```

In a terminal, and without `--verbose`, a progress display below these
lines shows the running step with a bar, and the running analyzer's own
bar if it reports one; it disappears at the end. A cache hit says
`Reused cached map … (snapshot unchanged)`, unchanged outputs `Kept …
(unchanged)`, and a source that failed `Acquired 2 of 3 sources …;
messaging kept from the last snapshot`. Warnings name Java classes without
their package and say where they come from only with `--details`; errors
always say where. `--details` also writes a line per source and per
analyzer. Logs of `--verbose` go to standard error too.

`build`, `run` and `diagram sequence` keep what the analyzers found in the
map cache (`cache` in the configuration, default `sdmap/cache`) and reuse it
while the snapshot, the configuration and SDMap itself are unchanged: then
the JARs are not analyzed again, and the result is the same. A refreshed
acquire of an unchanged JAR keeps the cache valid, because only the
retrieval time changes. `--no-cache` analyzes in any case and replaces the
cached map. With `--verbose`, the log says whether the cache was used and
how long each analyzer and each step of a cache hit took. A map is checked
against the specification before it is cached; a cache hit checks only the
SHA-256 the cache file carries, not every element again; the file is in
Erlang's external term format and is never loaded as code. A cache file that
cannot be used (damaged, truncated, from another SDMap version) is reported
as warning `[invalid_cache]` and the JARs are analyzed again.

`build` and `run` also write the **query index** into the cache
(`index-<id>/`): the map and each of its views, projected and indexed
once, in files from which `query` and `diagram sequence` read only the
rows a question needs. On a map of 400,846 elements, a query or diagram
then takes about half a second, most of it the start of `sdmap`, instead of
25 to 50 seconds; writing the index adds about three minutes to a build
of that map and takes about 1.5 GB of disk per view. The index is written
once per map and views; a query without it, or with a damaged one
(`[invalid_cache]`), reads the map cache as before.

`build` and `run` also remember in the cache which files each output wrote,
with their SHA-256. If an output would get the same map, configuration,
views and SDMap code again, and its directory still holds exactly those
files, it is not rendered again: the build reports it as
`kept sdmap/map (unchanged)` and leaves the directory as it is. A file
changed, removed or added by hand renders the output again. `--no-cache`
renders every output.

`clean` removes what SDMap wrote: every output directory that carries SDMap's
marker file `.sdmap-output` (one without it is reported as `[not_removed]`
and kept, exit code 1), the cache's own files, and the snapshot's manifest
and blobs, including those of `frozen` sources, which the next acquire then
reads anew. Folders that become empty are
removed up to the folder of the configuration; the sources themselves are
never touched. It prints what it removed.

`query` answers small questions about the built map, for people and for
coding agents that should not read a whole map. It reads the map **only
from the map cache** and never analyzes: if `build` or `run` has not built
the current snapshot yet, it fails at once with `[no_map]` (exit code 2).

- `find TERM`: elements whose key or name contains `TERM`, ignoring case;
  exact matches first, then those that start with it, then the rest.
- `show ELEMENT`: one element with its attributes, its parents and the
  number of its links by type.
- `links ELEMENT`: the elements reached over links, breadth first, up to
  `--depth` steps (1 to 5, default 1); `--direction out` (default) follows
  links from the element, `in` links to it, `both` either way.
- `entries`: the HTTP endpoints, scheduled jobs and message channels the
  system offers and the remote endpoints it requests, each with the methods
  that realize it. The public Java API (`java` contracts: public and
  protected methods of public classes) is listed only if the map has none
  of these, as a library has none; standard error then says so
  (`[java_api]`). `--technology T` (repeatable) lists the contracts of
  these technologies only, `java` included if named; `--exported` keeps
  only Java API in packages that the module descriptor exports.
- `chain ELEMENT`: what happens from a method or a contract on, depth
  first, up to `--depth` steps (1 to 20, default 8): the calls of code
  and the contracts it uses (`requests`, `publishes`, `writes`,
  `requires`), in the order of the code, and from a contract the code that offers a
  contract with the same contract id, or one that a `matches` link joins
  with it (`exposes`, `listens`, `handles`), in any source of the map.
  From an interaction of a user interface it goes to what offers it (a
  form, a link) and then to the classes and data types it `carries`. A
  `configuration` contract ends the chain, and so does stored `data`,
  unless a `trigger` stands for data arriving there (such as files in a
  folder that one system writes and another one is started by): then the
  chain goes on to the code that handles it. Each element is followed once; a later step to it is marked
  `(shown above)`. Text output indents each step by its depth.

  A JAR that several applications of the map contain is in the map once
  and uses the events and tables of each of them. `chain`, `impact` and
  `path` follow it in the application the chain is in: from an endpoint
  of one application, to that application's listeners and tables only.
  From a method of the JAR itself they show every application.

  In a view with abstractions (the default `augmented`), the chain goes
  from contract to contract instead, as the web map shows it: a method
  that offers a contract appears as its bean (with the method's name in
  parentheses), and its steps are the contracts its code uses, through
  helpers, lambdas and other beans, in the order of the code, including
  the tables it reads (which the chain of `--view code` does not follow). Each says
  when it happens, read from the methods' control flow: `always`, the
  conditions before it (`if express()`, `if not (stock())`, `if the
  condition on line 24 holds` where the analyzer could not name it), or
  `(condition unknown)`; `after …` the calls before it that reach no
  contract; `then, after …` an earlier use it always follows;
  `while … runs` earlier uses that run in parallel and that the method has
  not waited for yet; and `(no
  provider in the map)` for a request or message that no source of the map
  serves. `--view code` keeps the chain of every call.

  Before a method or a contract, the chain passes the code that
  intercepts it (filters, interceptors, aspects, framework behaviour
  such as transactions), from the outside in, as `intercepts` steps with
  their stage and phase (`(transport, before)`, `(invocation,
  after_throwing, only on failure)`); a call within one class passes no
  proxy. Code round a call that does more once it has gone on to it comes
  again behind the call, marked `(goes on)`, with the rest.
- `impact ELEMENT`: what a method or a contract sets off and what sets it
  off, as Markdown over the whole map, without the decisions and without
  a depth. Each section shows only if it has items. `element` names it
  with its stereotype (`«service» OrderService`, `«sql» inventory`: the
  technology of a contract, the kind of a part of the user interface, the
  stereotypes of a component, or the type) and its source. `triggered by` lists the entries of the map
  (those `entries` lists) from which the element can be reached, other
  than the element itself; a message channel that no code of the map
  sends to says `(no publisher in the map)`. `effects` lists the
  contracts that the element and the code it calls (also by dispatch, to
  the implementations that the web map's activity shows for the call)
  read, write, request and send to (`read «sql» customers`), and on the
  other side of a request, message or watched data that code of the map
  receives, what that code does, indented under the effect it lies
  behind: each once, in the order of the code (what a method does itself
  stands between its calls where the code makes it; a lambda counts
  where it is used), and where it is made at several places, at the one
  with the fewest requests and messages between, so that a table a
  method writes itself stands on its level even if a listener of its
  event writes it too. Where the code right behind another request,
  message or watched data makes such an effect too, a line names it there
  with `(repeated)`, without what lies behind it (`write «sql» stock
  (repeated)` under the event whose listener writes the table as well; in
  JSON, the list `repeated` next to `downstream`, each with the contract
  it is behind as `through`). An effect has `(possible)` if only a call by
  dispatch that may reach several methods (unless each of them runs: a
  listener method that several beans inherit runs once for each bean, and
  so does what it calls on `this`), a method of an object that
  the code hands to a library (`executor.execute(new Task())`), code
  that runs only where a place fails (such as the handler of an
  exception), an aspect that may not run or may not go on to the method it
  intercepts, or a `matches` link leads to it, `(after commit)` or `(asynchronous)` if its listener runs after
  the sender's transaction or outside the sender's thread (it may then
  happen later than what follows it in the list; in JSON, `later`; not
  if a listener that runs while the sender waits makes it too: those
  come first), and
  `(no listener in the map)` or `(no provider in the map)` if no code of
  the map receives the message or the request. The search visits every
  method and contract it can reach, so the lists are complete; it stops
  only after 100,000 visits, and a last item then says so. `--limit` cuts each
  section. `--details` adds the key, the id (its first 8 digits) and the
  artifact, package and class the element is in, and under each item the
  methods it comes through (`via "Orders.save"`) and its id and key
  (`id "0b84ee98", key "sql io.sdmap:order-app orders"`): in double
  quotes, so that either can be copied into another query. For the decisions between a trigger and an effect, ask `path`. It
  reads the whole map in every view; the view only names the methods. A
  class or a bean stands for its methods and a data type (such as a gRPC
  message) for the operations that carry it. A package or an artifact is
  no start (`[unsupported_start]`). The effects of code that intercepts a
  method (such as an audit aspect that writes a table) are the method's
  effects too, and such code is set off by the entries of the places it
  intercepts. For a class, a data type or a table, a last section
  `shown to users` lists where its data meets a human: the interactions
  that carry it (`carried by «web» POST /owners/{}/edit, input
  firstName`) and the screens and fields that present it, with their
  screen and the fields they name (`shown by «field» Last Name (screen
  Find owners), edits lastName`). It follows `maps` from a table to its classes and
  `copies` and `derives` to the classes whose values reach them, such as
  a form object.
- `path FROM TO`: what lies between two elements (as for `impact`),
  such as a trigger and an effect that `impact` lists: the effects on the
  way, the decisions that `must be` a branch for the flow to reach `TO`
  (`◇ c1`, `(every pass)` inside a loop `↻`), the target (`← target`),
  and under `side exits` the branches that leave the way. Decisions are
  numbered in the order of the output, cut to 40 characters in the tree,
  and given in full with their method and line under `conditions`.
  `--depth` (1 to 20, default 8) counts the links followed, calls
  included. If there is no path, standard output is empty and standard
  error says so (`[no_path]`), and whether there is one the other way.

  The text of `impact` and `path` has ANSI colors (section headings bold
  cyan, writes red, reads blue, requests and messages magenta, decisions
  yellow, the target green, notes dim) with `--color always`, and with `--color auto` (the
  default) when standard output is a terminal, `NO_COLOR` is unset and
  `TERM` is not `dumb`. `--color never` and output to a pipe or a file
  give the same bytes as before. With the map server, the client decides.
- `aspects ELEMENT`: cross-cutting behaviour, from the whole map. For a
  method or a contract (a class or a bean for its methods), what
  intercepts it, one line per place and interceptor from the outside in
  (by stage, then order): `intercepted`, the place, the code that runs,
  stage and phase, mechanism, binding, pattern and order, and `on objects
  of …` if it holds only for the objects of these classes. For code that
  intercepts (an advice method, a framework interceptor such as `aspect
  spring transaction`), where it runs, one `intercepts` line per method
  or contract. `--limit` cuts each list; a last line says how many more.
- `views`: the views of the map, the default first, one per line with its
  layers and abstractions (`none` if it has none). It takes no `--view`.
- `similar ELEMENT`: the data structures (classes, tables, messages) that
  hold the same data as `ELEMENT`. First those that facts of the map join
  to it (`maps`, `copies` and `represents` links), as `proven` with the
  link type; then the estimates of the map's inferencers (`inferences` of
  kind `similar`, see [`similarity`](../plugins/similarity/)), the highest
  value first, as `~ 0.83` with the method and the field pairs
  (`fields id=customerId, email=email`, the field of `ELEMENT` first). The
  value says how well the fields match; it is not a probability. JSON
  results have `"estimate": false` and `"proven"`, or `"estimate": true`
  with `"value"` (0 to 100), `"method"`, `"model"` and `"attributes"`. It
  looks at the whole map and takes no `--view`; a map built without
  inferencers has no estimates, and standard error says so
  (`[no_inferencers]`). The map server leaves it to the client. Proven
  partners list the field pairs of their link (`maps`: field and column,
  `copies`: from and to).
- `family ELEMENT`: the families of data structures that hold `ELEMENT`
  (`inferences` of kind `family`), the highest value first. Text output
  prints each as a matrix: a line with its value and size, a line per
  structure, then a line per meaning with the field of each structure in
  the order of the structure lines (`-` where a structure has none). JSON
  results have `"value"`, `"method"`, `"model"`, `"elements"` (in the
  form of the map schema) and `"attributes"` with `"meanings"`. Like
  `similar`, it looks at the whole map and takes no `--view`.
- `complete WORD`: for the Bash completion (below), the names and keys
  of the elements in the view that start with `WORD`, ignoring case, each
  once, sorted, one per line as they are (references with control
  characters are left out). If there are more than `--limit`, a last line
  `# N results, showing M; common prefix:` gives, after a tab, the prefix
  that all of them share. JSON results have `"references"`, `"total"` and
  `"common"`.

`--view NAME` picks the view of the map a query sees, as in the web map:
the configuration's `views`, or without them `augmented` (all
abstractions: a Spring bean stands in for its class and the class's
members, a component of an OTP release for its module) and `code` (no
abstractions). Without `--view`, the first view
is used, so `augmented` for a map with abstractions. In every view, code
is shown only if other code may use it: types and members that are
`public` or `protected`, without synthetic and bridge methods, inside a
shown type. A call into a hidden function (a private method, a lambda) is
followed to the shown functions it calls, at the place in the code where
the hidden function is called, and keeps `dispatch` where the call of the
shown function has it. What the hidden function reads, writes, requests,
publishes or renders, the shown function that calls it does. With `--view` naming a view without abstractions, such as
`code`, `entries` lists the public Java API (`java` contracts) along with
the endpoints, channels and triggers. An unknown name lists the views
there are.

`ELEMENT` is an id, a unique id prefix of at least 8 digits, `TYPE:KEY`
(`unit:com.example.Foo`), `TYPE:NAME` (`channel:OrderPlaced`, where a class
and its event share the name), a key or a name. A Spring bean and its class
share their key, but each view has only one of them. A reference that
names several elements is ambiguous and the candidates are listed
(`[ambiguous_element]`, exit code 2). `--type` (repeatable) keeps
element types for `find` and `entries` and link types for `links`.
`--limit` (1 to 1000, default 50) cuts the list.

`--format text` (default) prints one line per element with tab-separated
columns (type, key, name, the first 12 digits of the id) and, if the list
was cut, a last line starting with `#`. Text from the map comes from the
analyzed code: control characters are written as `\u{…}` escapes and
values longer than 200 characters are cut. `--format json` prints one
canonical JSON document:

```json
{"format": "sdmap-query/1", "map": "…", "sources": [{"id": "…", "snapshot": "…"}],
 "query": {…}, "results": […], "total": 120, "truncated": true}
```

Elements in it have the form of the map schema; `sources` says which
snapshot the answer comes from. The same map and arguments give the same
bytes. See [`golden/sample-app.queries.txt`](test/golden/sample-app.queries.txt)
for examples.

`diagram sequence` builds the map from the snapshot like `build`, offline,
writes no outputs, and prints the Mermaid sequence diagram of one entry point
to standard output, for example with more levels of calls than the `mermaid`
output writes:

```sh
sdmap diagram sequence "GET /owners/{id}" --depth 4 > owner.mmd
```

`ENTRY` is the name, key or id of an entry element (an HTTP endpoint, a
message channel, a scheduled job) or the key or id of a method. `--depth`
(1 to 20, default 1) is how many levels of calls it shows. A request or a
published message goes to the contract and on to the methods of the map
that serve it or listen on it (asynchronous for messages), also in another
source of the map. Cross-cutting behaviour (filters, interceptors,
transactions, aspects) is a frame round the calls it intercepts, from the
outside in. An unknown entry lists the first ten entries of `query entries`. The
same snapshot, configuration, entry and options give the same text.

`--view NAME` picks the view, as for `query`; without it, the first view.
In a view with abstractions (the default `augmented` of a map with Spring
beans), the diagram draws the chain of `query chain` in that view: the
beans and the channels, tables and outside services they use are the
lifelines, the uses of contracts are the messages (a request answered by
the bean that serves it, a message through its channel to each listener),
a use under a condition stands in `opt` (or with its opposite in `alt`),
and the calls that reach no contract are notes over the bean. There,
`--depth` is how many contracts the diagram follows further. In a view
without abstractions (`--view code`), the diagram shows every call as
above.

Messages to methods show the names and types of the parameters and the
result, such as `findById(id: long): Optional<Owner>`, where the class
files record them.

With `--structures`, the output is Markdown instead of one Mermaid
diagram: each sequence diagram under a heading, then, for each method a
message goes to whose parameters or result refer to classes of the map,
the class diagram of that data structure, each once, in the order of the
messages:

```sh
sdmap diagram sequence "GET /owners/{id}" --view code --depth 3 --structures > owner.md
```

`diagram structure` prints only the class diagram of one data structure:
of a method (a box «parameters» with its parameters and `→ result`), a
class or a data type (such as a gRPC message). Every class of the map the
structure reaches appears once, with its fields, enum constants or message
fields, and an association for each field that refers to another one,
with its role and multiplicity: `List`, `Set`, arrays and `repeated` give
`0..*`, `Map` its value type with `0..*`, `Optional` `0..1`;
`ResponseEntity`, `Mono` and `CompletableFuture` count as what they hold.
Library types stay field types. At most 60 classes; a note counts the
rest. `ENTRY` is the id, key or name of the method, class or data type,
or a method as `Class#method` (with or without its parameter types):

```sh
sdmap diagram structure "OwnerRepository#findById"
```

With `--similar`, `diagram structure` compares a class, a table or a
protobuf message with the structures that hold the same data, as one
Markdown table ("compare all"): a column per structure, the structure
itself first, then those that links prove (`proven: maps`), then the
estimated ones, the highest value first (`~ 0.83` in the column head); a
row per meaning, the structure's fields in their order, each partner's
paired field beside it with the pair's value, then the fields of partners
that pair with none of them. It reads the whole map with its estimates
and takes no `--view`; without inferencers, standard error says so
(`[no_inferencers]`).

```sh
sdmap diagram structure owners --similar > owners.md
```

`map-server` keeps the map of one configuration in memory, so that `query`
and `diagram` answer in milliseconds instead of reading the map
cache for each call (on a map of 253,539 elements: 7 to 60 ms for most
questions, against about 13 s without the server). It reads the query
index that `build` wrote into memory, which takes about as long as
reading its files once (and as much memory as they take on disk), and
then reads only the rows a question needs. Without a usable query index, it reads the map
cache instead and computes an index of the whole map and one per view in
memory, once per load; `status` says where the map came from:

```sh
sdmap map-server start      # loads the map from the cache, waits until it is ready
sdmap query find Owner      # answered by the server
sdmap map-server status     # state, map, memory, requests; exit code 3 if it does not run
sdmap map-server stop       # also: restart
```

While it runs, `query` (but for `query similar` and `query family`) and `diagram sequence`
for the same `sdmap.json` go to the server; the answers are the same bytes as without it. Without a
server, with `--no-cache` or `--verbose`, or for another configuration,
the command runs as before. The server reads the map only from the cache.
If it finds the query index damaged while answering, the command answers
without it and warns. When `sdmap.json` or the snapshot changes, it keeps answering from
the loaded map and marks each answer stale (a `[stale_map]` warning, and
`"stale": true` in JSON) until `build` or `run` has cached the new map.
It then lets go of the loaded map and loads the new one, so that only one is
in memory; the next question waits for it. A new name alone, or a source
acquired again without changes, is taken over at once.

The server listens on `127.0.0.1` only, on a random port, and accepts only
requests with the token from `map-server.state` in the map cache folder
(readable only by its owner); it logs to `map-server.log` there. It runs
until it is stopped; `--idle-timeout MIN` stops it after that many minutes
without a request, and `--max-memory MB` stops it if the loaded map takes
more. `sdmap clean` stops it. After an update of SDMap, the next
`sdmap build` or `sdmap run` stops it and starts one of the new version with
the same options, one after the other, so that only one map is in memory.
Commands in between run without a server or wait until the new one has loaded
the map. If no new one can be started, a warning says so
(`[outdated_map_server]`). A server also stops, within a minute, when its
`map-server.state` is gone or of another server. The shell function `sdmap` (`shell/sdmap.sh`)
talks to the server itself, without starting a container or a BEAM, and
starts it as a detached container on the host's network (as a process with
`SDMAP_ENGINE=native`).

`diagnose map` measures how smoothly the UML view of the built web map runs.
It starts a headless Chromium, Chrome or Edge, opens the `webmap` output of
the configuration offline, and drives it along random but repeatable paths:
zoom with the mouse wheel, pinch, pan, jump to search entries, switch views
and Fit. Then it prints, per path, how often the view was redrawn, how many
animation frames were slower than 20 ms (one frame missed at 60 Hz, a
noticeable stutter), 34, 50 and 100 ms, and the ten slowest with the step and
what was drawn:

```text
sdmap diagnose map: HeadlessChrome/131.0.6778.85, CPU slowdown 4, 60 steps per seed
map: 6900 search entries, 2 views
frame times depend on the machine: compare runs on the same machine, not absolute values

seed 7: 4210 frames, 389 redraws, slower than 20 ms: 31, 34 ms: 12, 50 ms: 5, 100 ms: 0, slowest 83 ms, page errors: 0
      83 ms  wheel in   zoom   3.1 doublings over Fit, boxes 113, edges 0, diagrams 13, loading 6
      …
```

The output holds only numbers and step names: nothing of the map's content,
no paths and no messages from the page, so it can be passed on from a
confidential project. Nothing goes over the network and nothing is written
but a temporary browser profile, which is removed afterwards.

- Each `--seed` (1 to 4294967295) is one path; the same seed walks the same
  path. Default: 7, 21 and 42.
- `--steps` per path, 1 to 1000, default 60.
- `--slowdown` slows the browser's CPU down, 1 (not at all) to 20, default 4,
  so that stutters show on fast machines too.
- `--output` picks the web map by its `path` in the configuration, if there
  are several.
- `--browser` is the browser's executable. Without it, `SDMAP_BROWSER`, else
  the first of `chromium`, `chromium-browser`, `google-chrome`,
  `google-chrome-stable`, `chrome`, `microsoft-edge` and `msedge` on the
  `PATH`, else Chromium, Chrome or Edge in `/Applications` on macOS. In the
  container image, build it with `--build-arg BROWSER=chromium`.

It needs a POSIX shell (Linux or macOS). The browser keeps its sandbox,
except as root or inside a container, where Chromium cannot start with it.
If it exits at once with the sandbox (some hosts restrict the user
namespaces it needs), it is started again without it, and the first line of
the report says `(without sandbox)`.
Frame times depend on the machine and the browser draws without a GPU in a
container, so compare runs on the same machine rather than absolute values.
A path that fails (for example a timeout) is reported and the exit code is 1.

`update` does nothing in the CLI: it prints a hint and exits with code 2.
The Bash function `sdmap` in [`shell/sdmap.sh`](shell/sdmap.sh), which runs the
container image or, with `SDMAP_ENGINE=native`, the release, handles
`sdmap update` itself (see [Installation](../docs/installation.md#shell-function)).

Bash completion for these commands is in
[`shell/sdmap-completion.sh`](shell/sdmap-completion.sh); `shell/sdmap.sh` loads it.
After `--view` it offers the names of the views: `build` and `run` keep
them in `views.txt` in the cache, so a Tab does not start `sdmap`. Before the
first build, or if the configuration names another `cache` folder, the
completion asks `sdmap query views`.

After `query show`, `links`, `chain`, `impact`, `similar`, `family` and
`path` (both elements), and after `diagram sequence` and `structure`, a Tab
completes the element from the map: the names and keys of the elements in
the view that start with what you typed, ignoring case, as `sdmap query
complete WORD` gives them. With one match it inserts it, quoted for the
shell (`new\ CleanupJob\(\)`, or inside the quote you opened); with more
than 50 it completes only as far as they all agree. While the project's
map server runs, the completion asks it directly and answers at once.
Without it, `sdmap` answers from the cache, which takes a while (the
function of `shell/sdmap.sh` starts a container for each Tab); a hint once
per shell says to start the map server.

| Exit code | Meaning |
|---|---|
| 0 | Done; warnings may have been printed |
| 1 | Done, but with errors (a source could not be read, an analyzer or output failed); everything else was processed |
| 2 | Nothing was done: wrong usage, invalid configuration, or no snapshot yet |

Problems go to standard error, one per line, with a stable code in brackets
and where they happened, for example:

```text
error: the JAR does not match the pinned revision (it is sha256:…) [revision_mismatch] (path=app.jar, source=app)
```

## Bundled plugins

| Kind | Type | Package |
|---|---|---|
| Connector | `jar` | [`sdmap_jar`](../plugins/jar/) |
| Analyzer | `jar` | [`sdmap_jar`](../plugins/jar/) |
| Analyzer | `spring` | [`sdmap_spring`](../plugins/spring/) |
| Analyzer | `flyway` | [`sdmap_flyway`](../plugins/flyway/) |
| Analyzer | `jpa` | [`sdmap_jpa`](../plugins/jpa/) |
| Analyzer | `reactor` | [`sdmap_reactor`](../plugins/reactor/) |
| Analyzer | `grpc_java` | [`sdmap_grpc_java`](../plugins/grpc_java/) |
| Analyzer | `grpc_spring` | [`sdmap_grpc_spring`](../plugins/grpc_spring/) |
| Analyzer | `lognet_grpc` | [`sdmap_lognet_grpc`](../plugins/lognet_grpc/) |
| Connector | `otp_release` | [`sdmap_beam_analyzer`](../plugins/beam/) |
| Analyzer | `beam` | [`sdmap_beam_analyzer`](../plugins/beam/) |
| Connector | `maven` | [`sdmap_maven_analyzer`](../plugins/maven/) |
| Analyzer | `maven` | [`sdmap_maven_analyzer`](../plugins/maven/) |
| Connector | `sdmap` | [`sdmap`](../plugins/map_references/) |
| Analyzer | `sdmap` | [`sdmap`](../plugins/map_references/) |
| Inferencer | `similarity` | [`sdmap_similarity`](../plugins/similarity/) |
| Output | `webmap` | [`sdmap_webmap`](../plugins/webmap/) |
| Output | `mermaid` | [`sdmap_mermaid`](../plugins/mermaid/) |
| Output | `json` | [`sdmap_json`](../plugins/json/) |

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt). A commercial license is available
from the copyright holder.
