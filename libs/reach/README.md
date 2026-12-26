<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Reach library (`sdmap_reach`)

Where a chain of a Software Documentation Map goes on from a contract, as
steps 3 and 5 of the specification's "Following a chain" say, and which
methods a dispatched call may run (step 1 and "Narrowing a dispatched
call"), shared by every reader that follows a call to the code handling
it: the core's query and the outputs (such as the web map's activity
diagrams).

| Function | Does |
|---|---|
| `SdmapReach.from/2` | Whether the chain ends at a contract, and the contracts whose code it goes on to |
| `SdmapReach.to/2` | The contracts from which a chain goes on to a contract |
| `SdmapReach.offerers/2` | The code that offers a contract (`exposes`, `listens`, `handles`), each with its link and whether it is only possible |
| `SdmapReach.access/2` | How to read a map given as lists of elements and links |
| `SdmapReach.homes/2` | The applications that share code: an artifact that several of them contain has a link to the contract of each (rule 9) |
| `SdmapReach.home/2`, `SdmapReach.behind/4` | The application a chain is in at an element, and at the code behind a contract |
| `SdmapReach.own/3` | The steps of code that a chain in an application follows: of the links to the contract of each application, the one to its own |
| `SdmapReach.others/2` | The applications a chain backwards is not in if code uses a contract |
| `SdmapReach.CallTargets.find/2` | What all dispatched calls of a map run, found once: the core keeps it with the map and hands it to the queries and outputs |
| `SdmapReach.CallTargets.object/2` | On which object a method calls another, of which classes, and with `SdmapReach.Passing.through/4` which interceptors that call passes |
| `SdmapReach.Dispatch.targets/5` | For a dispatched call in a method's code: each class the object may be of, with the method that runs for it |
| `SdmapReach.Dispatch.implementations/2` | The methods with code that override or implement each method |
| `SdmapReach.Dispatch.reached/2` | For each dispatched call of a method, the methods that the places making it reach together |
| `SdmapReach.Dispatch.followed/4` | The methods to follow for a `calls` link, given that |
| `SdmapReach.Order.in_order/3` | The steps out of a method (its calls and what it uses) in the order of its code, as "The order within a method" says |
| `SdmapReach.Order.calls_to/2` | The places in a method's code that call a method |

Readers pass how they read the map (`t:SdmapReach.access/0`), so the same
rules hold for an index, a streamed graph and plain lists. Results are
sorted by stable keys and do not depend on the order of the input.

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt)
