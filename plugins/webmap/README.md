<!--
SPDX-FileCopyrightText: 2026 financelurker
SPDX-License-Identifier: AGPL-3.0-only
-->

# Web map output (`sdmap_webmap`)

Output `webmap`: renders the map as a static web page that works offline,
opened straight from disk. No server and no network access are needed.

## UML view

The map as nested UML diagrams (built by [`sdmap_uml`](../../libs/uml)): a
component diagram of the artifact, a package diagram of its code, a class
diagram per package, down to the members of each class.

The component diagram shows the artifact's interfaces in UML notation: the
HTTP API and the gRPC API it provides as balls on the left border, the database and the
configuration it requires as sockets on the right, each with its name and
count. A click on one selects the area inside the component that lists its
content. Each level of structure (component, part, bean) has ports of its
own, a square on its border with a stem and a ball or socket, sized to
that level, and the levels open one after the other as you zoom in: first
a line from the component's port to the border of the part that uses it;
then the part's own ball or socket and its beans as boxes, with a line
from the part's port to each bean behind it; then the whole of the bean's
own level at once: its own port, a line inside it to the contracts the
interface lists (such as the request a gRPC method takes and the
response it gives back), the contracts beside it and its methods, wired
to those contracts. Only the flow inside a method waits for more zoom.
Parts are as wide and as high as their content, and each line from or to
a port starts and ends at the edge of the port's square. Beside each
port lies the box of its interface (its card) once the component's text
is readable, with a dotted line from the port's name to it: the
configuration as a list of its keys, the database as a class diagram of
its tables with their columns, types and primary keys.

- **Zoom** goes from one diagram into the next; the more you zoom in, the
  more details become readable. Small boxes show their name as a label,
  which gives way to the box's own text once that is readable.
- **One view:** the map shows its augmented view only: where code is
  represented by something more abstract (a class by its Spring bean, its
  bean framed by its stereotype: Web, gRPC, Services, Persistence, Setup,
  Components; a module of an OTP release by its component, framed by its
  behaviour, such as Analyzers), the abstraction stands in place of the
  code, with the links of the code drawn between the abstractions. Code
  shows only where nothing represents it. Configured views of the map are
  ignored here.
  Searching for a represented class finds its bean.
- **Select** with a click whatever is shown, at every zoom level: a box,
  a member (anywhere on its row), a port, a behaviour, a line, or a node,
  step or message of its activity or sequence (see below). A line between
  two boxes is selected as a whole, also by its label, its arrow head or
  the ports at its ends: the panel names its kind and its ends, each a
  jump to its box. A line between a behaviour and a contract selects the
  contract. The details panel
  shows where it sits, its details and its links in and out; links to
  what is on screen are drawn as lines. A click only selects; a double
  click goes there: it zooms to a box or member, follows a call, or zooms
  into a step. Following a link or a search result flies to that element.
- **Large package diagrams:** more than 40 packages are laid out as a
  nearly square grid by dependency layer and draw no edges, which would be
  unreadable at that number. Selecting a package draws arrows to the
  packages it uses and that use it, and lists both in the details panel.
- **Mermaid:** a selected diagram shows its Mermaid text, to copy into other
  documents.
- **Behaviours:** a bean shows its state (its
  properties from plain getters and setters, shaded green) and a box for
  each of its behaviours: the methods that offer its entries (endpoints,
  jobs, …) and its public operations, one below the other, from seven on
  inside one box "Behaviour (n)". Beside the bean lie two regions: left
  "Triggers", what starts its behaviours, right "Uses & effects",
  everything else they use or bring about: what they read, need, write,
  send or call. A served operation that carries messages (such as a gRPC
  method) shows as its request with its fields and, right below, its
  response, whose line runs back to it from the behaviour. Each contract
  is there once, drawn by its shape (a table as a cylinder, a channel as
  a pipe, a call as a box with a ball, …) and coloured by its category
  (data, control, configuration), with its technology, the number of
  behaviours that use it, and a line to a port of each: solid for what
  starts a behaviour, dashed for data and effects, dotted for what lies
  only deeper in its flow ("deeper"). A behaviour with more than six
  contracts on one side, or more than its height holds ports for, takes
  them in through one port: their lines meet on a bus beside it, which
  leads into the port with their number. Behaviours that use the same
  contracts lie next to each other, and each contract as near them as
  room allows. Selecting a behaviour leaves its own contracts and lines
  strong and fades the others; a click on a contract selects it, a double
  click goes there. Zooming into a behaviour shows its activity (below) or
  its sequence diagram: the toolbar's "behaviours show" switches all boxes,
  the dot at the top right of a box this box alone, and the link keeps
  both (`behaviours=sequence`, `switched=<box>:<element>,…`). The
  sequence diagram is drawn in the page from the calls of the map: the
  bean and the beans it calls as lifelines; a call of another bean's
  method, or of one of the bean's own behaviours, as a `ref` frame with
  that method's flow drawn small inside, to zoom into; the bean's private
  helpers followed into; getters and setters as marks of the state they
  read (◇) or write (◆), on the lifeline of their bean, or of the bean
  itself for objects that are no beans. A lambda's body is followed into
  too, so a request it makes is an arrow to its handler, as from the
  method itself. Branches and loops are not shown.
  A flow longer than 22 steps goes on in sections side by side, and stops
  after 200 steps.
- **Cross-cutting behaviour:** what the map's `intercepts` links say runs
  round a method (see the specification's "Cross-cutting behaviour") is
  a dashed frame, outermost first by `order`: purple for code of the
  application (a filter, an aspect's advice), orange for an interceptor
  that a framework provides (`«transaction»`, `«security»`, `«caching»`).
  Its label names what runs, its phase and the settings of the link. In
  an activity, the frames of the method itself (or of the entry it
  serves) go round the whole activity and those of a called method round
  the call; in a sequence diagram, round the whole flow and round the
  `ref` frame of the call. A call on `this`, or on an object that the
  code makes itself, is not framed by an interceptor attached through a
  proxy, since it does not pass it; where only some calls do, the label
  ends with `(possible)`.
  In an activity, a frame whose code has effects holds a step for them
  before the call (`before proceed()`), after it (`after proceed()`), or
  both, with the tables, calls and messages of that part beside it; the
  call shows what the method does itself. A step opens the activity of
  the code. A call folded into an internal step has no frames, and its
  effects include those of the code. A sequence diagram shows the calls of that code in its
  frame, before and after the call it intercepts, as `ref` frames of their
  own, and in the sequence of advice itself the methods that run where it
  goes on. In the activity of advice, the call that goes on to what it
  intercepts (`proceed()`) names the method that runs there, or how many
  may, and opens the first eight of them.
  Class diagrams show no frames: they are for data structures.
- **Same data:** if the map has estimates of the `similarity` inferencer,
  the panel of a class, table or protobuf message lists "Same data,
  proven" and "Similar, estimated", with links to them.
- **Activities:** the activity of a behaviour is the control flow of its
  method (of an entry: of the method that serves it), as an analyzer
  provides it (the JAR analyzer reads it from bytecode), drawn as a UML activity diagram inside a frame
  with the method's parameters on its left border and its result on its
  right one. A call of another bean or of a behaviour of the bean is an
  action with the rake symbol; a click on it selects the method it calls,
  and a double click flies to that method's behaviour box (or to the
  method), and the browser's Back button returns. The method of a class
  that no bean represents opens its activity from the panel (**Show
  activity**), beside its class's box, whatever language or framework the
  code comes from (see [Writing plugins](../../docs/plugins.md)). A click on any other
  node, or beside the nodes, selects the method of the activity; on a
  lambda or on a step that calls a helper, the lambda or the helper. In a
  sequence diagram, a click on a lifeline's head selects its bean, on a
  message or `ref` frame the method called. The node clicked is marked. Calls of
  the bean's helpers, of classes that are no beans, of libraries and of
  the JDK are folded into "internal" steps, one for each chain of them
  without a branch, which name what they call and the beans and resources
  that the helpers reach. Fields of an instance that a step reads stand
  left of it, those it writes right of it (also through getters and
  setters); reading an injected bean only names whom a call goes to and is
  left out. Decisions show their condition, or "computed" with the source
  line where the condition is computed; protected regions have dashed
  outlines and a zigzag edge down to their handler, which stands below
  them, named by the exceptions it catches; the guards of a decision
  stand where its edges leave it; loops return in lanes right of the
  whole, into the side of their head. Each `return` is an end of its
  own, with the value it returns where the data flow proves it
  (`return total`, `return getName()`; a text constant stands as `"…"`),
  so that branches that return apart stay apart. A branch that only
  changes local variables is a step "update i, total". A loop over the elements of a collection, an
  iterator or an array is one node at its head, "↻ for each Item i in
  items", with an edge "[done]" out of the loop. Where nothing else
  enters or leaves it, such a loop is laid out as a whole: its body in a
  column below and right of its head, the ways back in a lane right of
  the body into the head's side, "[done]" down on the left and below the
  body to the middle. So is a condition whose branch only adds steps:
  the branch below it, the way past it on the left, both meeting below
  the branch. What only walks the elements (`iterator()`, `hasNext()`,
  `next()`) and what the compiler adds is left out, as the attribute
  `steps` of the map marks it. The page lays each activity out once, in layers, and
  keeps the layout; the same activity has the same layout in every
  browser. A lambda or method reference handed to a call folded into an
  internal step is a chip on that call (`TransactionTemplate.execute(λ:59)`,
  `CompletableFuture.thenApply(ItemRepository::save)`), and the step opens
  the lambda's body or the method the reference names; a call that opens
  something itself is followed by a step for each. A lambda whose body
  makes a request stays a node of its own, named after it
  (`λ: Pricing/GetQuote → PricingEndpoint.getQuote(…)`), right after the
  call it is handed to. Creating an anonymous class of the application is
  a step that opens the methods it declares (`new Runnable { run() }`).
  Elements that go through a chain of operators (a step `chain` of the
  attribute `steps`, such as a Java stream) are one
  node, a tube of steps one below the other joined by object flow: each
  object node names the element type and how many there are (`Order [*]`,
  `Price [0..1]`), each step says what it does in fixed words for what the
  analyzer marked (see the table in `SdmapWebmap.Activity.Pipeline`), with the
  constants it is given ("group into batches of 100"), its lambda,
  method reference or call of the application as a chip, what a step that
  calls and waits receives as an accept event, and failing steps in red. A
  call of another bean among the arguments splits the tube. The tube keeps one
  geometry at every zoom level. Calls that only prepare a
  message with its generated builder (`newBuilder()`, setters, `build()`
  of a gRPC message that the map knows as a data type) make such a step
  "Prepare <message>", in blue, with the message as its output (or its
  builder, if no call builds it); in a sequence they are one step
  "Prepare <message>" on the caller's lifeline. Where the analyzer
  marks that the code creates an object one attribute after the other (a
  step `creation` of the attribute `steps`), that is a block "✎ Create
  <type>" instead. For Java it is a
  builder (`builder()`, a setter per attribute, `build()`, Lombok's
  among them), setters on a new object, a constructor that stores each
  argument in a field (a record), or a copy (`toBuilder()`, a `with`
  method that changes one attribute). The
  flow enters and leaves it by a port; inside, each attribute is a step
  "attribute ← value", or a box "attribute ←" holding the calls that
  compute the value, in order, each drawn and opened as anywhere else
  (getters too), with what is left of the expression below them. A call
  whose result feeds several attributes stands before them, its result
  flowing into each; a condition that only sets attributes is a decision
  inside the block. A routine that only sets part of the object it is given is
  a step of its own, holding the call; a step that adds an element reads
  "attribute += value". A loop over elements that only adds an element to
  one attribute each time stands whole in a box "attribute +=": its head
  "↻ for each …" on the flow, its body in a column beside it (the call
  that adds the element last, opening like any call) with the ways back
  to the head, and "[done]" leading out below it. Anything else
  between two setters splits the block, and
  the code is never reordered: two objects created in turn stay calls.
  The steps of the block are laid out as any activity. Blocks that
  create objects and pipelines have a port at the middle of their top
  and bottom, where the arrows end.
- **Zooming into calls:** once a node of an activity is large enough on
  screen, its text becomes a small tag at its top and the node shows,
  small, what it calls: an action the activity of the other bean's
  method, a lambda the activity of its body, an internal step its calls
  one below the other, each name broken into lines that fit, where each helper, and each method of a class
  that is no bean, shows its activity again; such code that calls a bean
  again shows that call as an action. So on as deep as the calls go,
  without a limit: once what a node holds fills the screen, the camera
  works in its units, and the link (`in=`) and the Back button keep where
  it is. A call of another bean's method that is no behaviour (such as a
  package-private or protected one) opens too: its activity is in that
  bean's file. A call where the application leaves itself by a contract
  (it `requests` an operation, `publishes` to a channel, `writes` or
  `reads` a dataset) opens nothing further, unless the method also calls
  further code of the application; a recursive call shows "↻".
- **Dispatched calls:** a call of an interface method, or of one that
  other methods override, is a decision with a branch per implementation
  in the map, named by its class. A lambda or method reference that
  implements the method is a branch too; a lambda's branch is named by
  its class and the line of its code (`[ImportController λ:60]`) and
  opens like any lambda. Which lambda reaches the call at run time the map
  cannot tell, so every lambda of the interface in the map is a branch.
  A call on a field that holds injected beans (or on what a getter, a
  loop, a map or a provider gives of it) has a branch only for the beans
  that the map names for that field (`points` of the `injects` link), so
  a class that is no bean, or a bean that another one is preferred to,
  is no branch. The effects shown at a call further up count the same
  branches, and so does `sdmap query`.
  A method reference handed to a call (`ports.forEach(Port::run)`) is
  followed the same way, and so is a call on a parameter of a lambda.
  The sequence shows the same targets, one `alt` for each place that
  makes the call. Zooming into a branch whose class inherits the method
  shows what runs for that class: a call the method makes on `this`
  reaches only the methods of that class (`AuditReport.header()` inside
  `Report.render()` called on an `AuditReport`).
- **Objects handed to libraries:** where the code hands an object of
  the application to code outside the map, which may call it back
  (`executor.execute(new Task())`, a `Thread` that is started, a listener
  that registers itself), a step `Task::run (possible)` stands behind
  the call and opens the method. Whether the library calls it the map
  cannot tell, so what it causes counts as possible, as in `sdmap
  query`.
- **Where the map ends:** a call of the application's own code that the
  map cannot follow is hatched and says why in red, after "⊣": `not in
  the map` (the method is not in the map, for example because a library
  type declares it), `no code in the map` (an abstract or native method)
  or `not followed` (the map has the code but no activity for it here).
  A call by reflection (`Method.invoke`) says `target unknown`.
  So does a lambda whose body does not open, and the branch of a
  dispatched call that nothing implements (`⊣ no implementation in the
  map`). A node is hatched only when the map ends at all of its calls,
  and then it opens nothing: hatched means there is nothing further to
  zoom into. A step with some calls that end the map and others that open
  is drawn as usual, says how many calls end the map, and hatches those
  calls when it opens. A click on such a call says the same in the panel, under "End
  of the map". Calls of libraries and the JDK end the map as expected and
  are not marked.
- **Data structures:** where a data structure is passed, zooming in
  shows it as one flat class diagram: the message, or the method's
  parameters and result as a box «parameters», on top, and below it
  every class it reaches, once, with its fields, associations (role and
  multiplicity next to the arrow head), enum constants and
  generalizations. A class that refers back up has a dashed edge right of
  the diagram, marked `↻`. At most 60 classes are shown, with a note on
  how many more there are. In a sequence diagram the class diagram of a
  called method stands in a frame "Data structure of …" under the
  message and in a `ref` frame under its name; in an activity, in the
  envelope of a gRPC message. Text still too small to read is a grey
  bar.
- **Data flow:** a table, topic, call or message drawn in an activity is
  picked as a whole with a click, and so is a class in a data structure;
  a double click flies to its own box. The details panel then shows who
  produces it and who consumes it: for a table who writes and reads it,
  for a topic who publishes to and consumes it, for a call who calls and
  serves it, for a message who sends and receives it (a response the
  other way round). Each is listed with the entry it is reached from (an
  endpoint, a gRPC method, a job, a listener) and the chain of calls from
  the entry's method down to it, every name a link; "no entry in the
  map" where no entry reaches it. The search goes at most 12 calls up and
  stops after 50 entries. A class lists the messages and methods whose
  data structure it is used in. These come from a file of the element's
  own (`uml/e/<number>.js`), loaded when it is selected, which also holds
  the element, so that the panel shows it even where its diagram is not
  loaded.
- **Parameters and results:** a click on a parameter or the result on
  the frame of an activity shows that value, not every use of its type:
  the method it belongs to, the entry it comes from or goes to (a path
  variable of the same name, marked "by name", the request, or the
  response body), and for a type that is a class of the map, the class
  and the data structures it is used in. Built-in types (primitives,
  `String`, dates, collections …) have no list of uses.
- **Effects outside the application:** what a call takes from outside
  (a table it reads) stands left of its node, what it gives out (a table
  it writes, a message, a request) right of it, in the shape of its
  kind: a table a standing cylinder, other datasets a stack of records, a
  topic, queue or channel a lying cylinder, an HTTP operation a box with
  a port, a file a sheet, a folder (with the patterns of its files) a
  folder. The action of a gRPC call shows, in place of its contract, the
  messages it carries as envelopes: the request it sends left of it,
  going in, the response it takes right of it, coming out. Nowhere else
  does an activity show gRPC messages: a call of code that makes a gRPC
  call further in, a lambda or internal step around one and the frame
  show the contract alone. A method that serves a gRPC method has them on the frame of
  its activity the other way round: the request coming in on the left,
  the response going out on the right. A method started by files
  arriving in a folder (a file trigger) has that folder with the
  patterns of its files on the left of its frame, as an accept event
  action. An envelope whose message the
  map knows field by field (a gRPC message) holds its data structure
  below its name (see above). Each kind has a solid colour of
  its own: data petrol, messages amber, calls green, channels violet. A
  call's own effects are filled in that colour; the effects of what it
  calls further in, down to where the application leaves itself, are a
  lighter tint, dashed, and say "deeper". A method's own
  code with effects that no call accounts for (such as a repository
  method it inherits) shows them on the borders of its activity.

Large maps stay fast: the build computes the layout once; the page starts
with the outer boxes only and loads each inner diagram from its own file
when it is zoomed into. A box shows its inner diagram as soon as it is
large enough on screen to make out the boxes inside, long before their text
is readable, with a grey placeholder while the file loads. The page keeps
at most 200 diagrams in memory, dropping those used longest ago, and draws
only boxes and edges in view plus a margin around it. While you pan and
zoom, the browser only moves and scales the picture it has already drawn;
the SVG is rebuilt when the view leaves the margin, the zoom has changed by
more than 1.6 times, or the view comes to rest. When you close in on a few
boxes, their inner diagrams load ahead of time; over many boxes at once,
such as a long row of packages, only the diagrams actually drawn load.

The layout is computed during the build with integer coordinates, so
every element stays in the same place from build to build.

### Drawing rules

The map must stay smooth on a computer without a graphics card, where the
browser paints every shape in software. The cost of a shape is its size
on screen, not the number of elements: one frame a million pixels wide,
dashed, cost seconds per frame deep inside a diagram. So the drawing code
follows these rules:

- Every shape of the diagrams is drawn through the drawing gate in
  `uml-draw.js`: `D.rect`, `D.rects`, `D.poly` (lines, polylines, paths
  through points), `D.circle` and `D.curve` (arcs and symbols). The gate
  finds the drawn area of the group it draws into and cuts a rect or line
  more than four times as wide or high as that area to the area plus a
  small margin (`LOD.T.shape.limit`). A circle or curve that large cannot
  be cut and is left out. A cut shape has the class `clipped`; a cut rect
  keeps its whole rect in `data-rect`, so tests still see where it is.
- The gate keeps dashes where they were: it moves the cut edges of a rect
  by whole dash periods and starts the dashes of a cut line where they
  stood.
- Text goes through the gate too (`D.label`, `D.text`). It cannot be cut:
  a text whose letters are taller than the screen is hidden. Browsers
  painted such letters as smears, and Firefox ran out of memory on them.
- Tests hold the rules: `test/drawing_rules_test.exs` fails on any shape
  that `uml.js` makes without the gate, and every check of the browser
  tests (`renderProblems`) fails on a shape more than nine times as wide
  or high as the screen.
- A change to these rules or to the limit is measured on large maps
  (the `large` test map and maps with deep nesting) without a graphics
  card.

## Files

| Path | Content |
|---|---|
| `index.html` | The page |
| `uml/map.js` | Start of the UML view: the outer boxes and the sources |
| `uml/d/<id>.js` | One inner diagram each, loaded when zoomed into |
| `uml/f/<id>.js` | The activities of the behaviours of one bean and of the helpers they reach, loaded when one of them is drawn |
| `uml/c/<id>.js` | The activities of the methods of one class that is no bean and that the behaviours reach, loaded when one of them is drawn |
| `uml/search.js` | The search index, loaded on first search; also names the ends of links |
| `assets/uml-lod.js`, `assets/uml-draw.js`, `assets/uml.js`, `assets/map.css` | The page's scripts and style: what shows at which zoom, the pieces it is drawn of, the diagrams |

Data files are scripts rather than JSON, because browsers do not let pages
opened from disk fetch files. The page shows every
attribute of an element but those that the specification marks as
internal (`SdmapSpec.internal_attributes/0`), which stay out of its files.

## Tests

Besides the ExUnit tests, [`test/browser/`](test/browser/) opens built maps
in Chromium and Firefox with [Playwright](https://playwright.dev) and checks
how they render: no script errors, text inside its boxes, boxes apart from
each other, inner diagrams inside their parents, every zoom level crisp at
rest; hostile
names stay text; long names show in full, broken into lines; behaviours of beans lie in their bean with their flows
inside them, one below the other and in sections where there are many,
with the contracts they use beside the bean; activities
show their nodes apart from each other, with the same layout in every
browser (`test/browser/golden/activity-layouts.json`, updated with
`SDMAP_UPDATE_GOLDEN=1`), jump from an action and back, and switch to the
sequence in the link; a map of
20,000 classes stays under fixed limits of loaded
diagrams and drawn SVG elements; at Fit and at several zoom levels, a
click on every kind of shape that is drawn selects something, and a line
the line itself. Playwright is a test tool only and never
part of SDMap. To run the tests locally:

```sh
SDMAP_BROWSER_FIXTURES=/tmp/maps mix test --only browser_fixtures   # builds the test maps
cd test/browser
npm ci --ignore-scripts && npx playwright install chromium firefox
SDMAP_BROWSER_MAPS=/tmp/maps npx playwright test
```

`SDMAP_BROWSER_SCREENSHOTS` sets where screenshots go (default
`test/browser/test-results/screenshots`), `SDMAP_CHROMIUM` a Chromium
binary to use instead of Playwright's own, `SDMAP_BROWSER_ENGINES` the
browsers to run in (default `chromium,firefox`), and `SDMAP_BROWSER_WORKERS`
how many tests run side by side (default half the CPU cores; CI uses 4,
one per core).

## License

[AGPL-3.0-only](LICENSES/AGPL-3.0-only.txt).

## License of outputs

A web map belongs to whoever generated it. The page, scripts and style that
the output copies from `priv/app/` into every web map carry the
[SDMap Output Exception](LICENSES/AdditionRef-SDMap-output-exception.txt): as
part of an output, they may be conveyed under terms of your choice. On their
own, or as part of SDMap or another program, they stay AGPL-3.0-only.
