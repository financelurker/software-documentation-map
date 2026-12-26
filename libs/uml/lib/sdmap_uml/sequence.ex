# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapUml.Sequence do
  @moduledoc """
  Sequence diagrams from the `calls` links of a map.

  An **entry point** is a method that the outside world reaches: a method
  that `exposes` an element (such as an HTTP endpoint), `listens` on a
  channel (such as a Kafka topic) or `handles` a trigger (such as a
  schedule). Its sequence starts
  with a message from the entry element to the method's class, followed by
  the calls the method makes, each a message from the caller's class to
  the callee's class (a message to itself for a call within one class).

  **Contracts.** A method that `requests` an operation or `publishes` to a
  channel (see `crossings/2`) sends a message to the contract, after its
  calls; the contract passes it on to each method of the map that serves
  the operation or listens on the channel, under the same contract id
  (also in another source of the map), and their calls follow as usual.
  Messages on a channel are asynchronous (an open arrow), except to a
  listener whose `listens` link has `synchronous: true` (it runs before
  sending returns, such as a Spring event listener); the message to the
  channel is synchronous if any of its listeners is. Contracts are
  lifelines of their own.

  **Order.** The calls of a method come in the order of their `order`
  attribute (see the specification of `calls` links): the order of the
  code, in which branches and loops are not resolved. Calls without `order`
  follow those with it, by id. The diagram says so in a comment.

  **Depth.** `depth` is how many levels of calls are shown below the entry
  method: 1 shows its own calls, 2 also the calls these make, and so on.

  **Dispatch.** A call marked `dispatch: true` (see the specification of
  `calls` links) may reach a method that overrides or implements the
  called one, directly or further down (`overrides` and `implements`
  links, see `dispatches/3`). The methods it may reach are those that
  `SdmapReach.Dispatch.reached/2` gives, as queries follow them; where the
  map does not tell, they are the called
  method, if it has code in the map (is neither `abstract` nor inherited
  from a library type, attribute `inherited`), and every overriding or
  implementing method with code. A call is shown as an `alt` fragment
  whenever the called method is an extension point: it is `abstract`
  (such as an interface method) or other methods of the map override or
  implement it. The fragment names the called method and has one
  alternative per method, labelled with its class (see `alternative/2`
  for the bodies of lambdas), in the order of their keys, also if there
  is only one: more may come at run time. An
  abstract method without implementations in the map gets a fragment
  that says so, unless it requests or publishes to a contract itself (a
  declarative client, such as a Feign interface): then it is a plain
  message, with its contracts below it. A call of an overridable method that nothing overrides,
  and of an inherited one that nothing in the map overrides or
  implements, is a plain message. There is no limit on the number of
  alternatives besides the limit on messages.

  **Labels.** A message to a method is labelled with its signature, with
  parameter names and result (see `SdmapUml.Signature.label/1`), such as
  `findById(id: long): Optional<Owner>`.

  **Lambda bodies.** A call to a synthetic method (such as the body of a
  lambda, `lambda$welcome$0`) is not shown as a message: the calls it makes
  appear in its place, as if the caller made them. As a method that a
  dispatched call may reach, it is one alternative, which holds the calls
  it makes and is empty if it makes none; a note says so where all are.

  **Preparing messages.** A run of consecutive calls that only prepare
  a message (the calls of its builder, see `SdmapUml.Prepare`) is one step
  "Prepare <message>", a note on the caller, instead of a message for
  each call. `builders` (see `SdmapUml.Prepare.builders/1`) names the
  classes whose calls do so; without it, every call is a message.

  **Cycles.** A call of a method that is already being expanded on the way
  down is shown once more, marked as recursion, and not expanded again.

  **Cross-cutting behaviour.** With `aspects` (see `aspects/2`), what
  intercepts a call (see the specification's "Cross-cutting behaviour")
  is a frame around it: a `rect` with a note that names it, as
  `SdmapUml.Aspects` makes the frames, from the outside in. Only what the
  call passes is there (`SdmapSdk.Aspect.Index.passes?/3`): a call within
  one class passes no proxy. The frames of the entry method, and those of
  the entry element with `side: "in"`, go round the whole diagram. Code
  that intercepts (an advice method) is a message from the caller to its
  class inside the frame, before the call for `before` and `around`,
  after it otherwise, with its own calls like the call's. The call stands
  where the code goes on to it (its step `proceed`), so what the code does
  later comes behind the call. A call that a
  framework runs asynchronously (concern `async`) is an open arrow.
  Frames hold no message of their own: a cut keeps them. A message to a
  contract that leaves code is framed by what it passes there (rule 7):
  what intercepts the clients it goes through (`clients`), outside what
  intercepts the contract with `side: "out"`.

  Where the code round a call does not always go on to it, the message
  says so, such as `ship() (possible)`; a call that never runs has no
  calls of its own, `ship() (never runs)`.

  A call of a method that reads or writes through the life of entity
  objects has, innermost, a frame of the callbacks that run there
  (`SdmapUml.Aspects.callbacks/3`): its note names the entities, the
  events and the callbacks that a framework provides; the callback
  methods are messages in it like advice.

  **Branches.** Methods that serve several entries, each in a branch of
  their own (such as a function with a clause for each command of a
  command line), have the calls of the branch named on the link to the
  entry (attribute `calls`, by method): the entry's diagram shows only
  these calls of the methods it names.

  **Size.** At most #{500} messages per diagram; a note says when more were
  left out.

  Lifelines are the classes in the order they first appear. Everything is a
  pure function of the elements and links given: a call into a method the
  map does not contain is not shown.
  """

  alias SdmapReach.{CallTargets, Passing}
  alias SdmapSdk.Aspect.Index
  alias SdmapSdk.Element
  alias SdmapUml.{Aspects, Mermaid, Signature}

  @max_messages 500

  @typedoc """
  An entry point: the element reached from outside and the method that
  serves it, with the ids of the calls that serve it of each method its
  link names.
  """
  @type entry :: %{
          required(:element) => SdmapSdk.Element.t(),
          required(:method) => SdmapSdk.Element.t(),
          optional(:calls) => %{String.t() => [String.t()]} | nil,
          optional(:beans) => [String.t()] | nil
        }

  @typedoc """
  A call: the called method and the calls shown below it; or a message to
  a contract, passed on to the methods that offer it; or a dispatched call
  with its alternatives, of which the body of a lambda is a `body` with
  the calls it makes.
  """
  @type call ::
          %{
            required(:method) => SdmapSdk.Element.t(),
            required(:recursion) => boolean(),
            required(:calls) => [call()],
            optional(:frames) => [frame()],
            optional(:async) => boolean()
          }
          | %{
              required(:contract) => SdmapSdk.Element.t(),
              required(:async) => boolean(),
              required(:synchronous) => MapSet.t(String.t()),
              required(:calls) => [call()],
              optional(:frames) => [frame()]
            }
          | %{
              required(:alternatives) => [call()],
              required(:called) => SdmapSdk.Element.t(),
              optional(:frames) => [frame()]
            }
          | %{body: SdmapSdk.Element.t(), calls: [call()]}
          | %{proceed: true}
          | %{prepare: [SdmapUml.Prepare.prepared()]}

  @typedoc """
  A frame of cross-cutting behaviour round a call: its note and the calls
  of the code that intercepts, before and after the call.
  """
  @type frame :: %{note: String.t(), before: [call()], after: [call()]}

  @typedoc """
  Where a method goes on to what it intercepts, by its id (its step
  `proceed`): behind how many of its calls, as `calls/1` orders them,
  behind what it calls and uses, which of the calls before the code makes
  again behind it, by the number of calls that they follow, and its line.
  """
  @type proceeds :: %{
          String.t() =>
            {non_neg_integer(), MapSet.t(String.t()), %{non_neg_integer() => [String.t()]},
             pos_integer() | nil}
        }

  @typedoc """
  The `intercepts` links that apply to a method or a contract, by its id,
  from the outside in, as `SdmapSdk.Aspect.Index.interceptors/2` or
  `SdmapSdk.Aspect.Index.resolve/2` give them.
  """
  @type interceptors :: (String.t() -> [SdmapSdk.Link.t()])

  @typedoc """
  The cross-cutting behaviour of a map, as `aspects/2` gives it: the
  `interceptors`, the callbacks round the accesses of each method
  through the life of entity objects (`SdmapUml.Aspects.callbacks/2`) and
  `outgoing`, what a call that leaves code along a link passes
  (`SdmapSdk.Aspect.Index.outgoing/2`), and where the code that intercepts
  goes on (`t:proceeds/0`), and the object that a method calls another on
  (`SdmapReach.Passing.lookup/2`). The interceptors alone stand for a
  map without callbacks or outgoing calls.
  """
  @type aspects ::
          interceptors()
          | %{
              required(:interceptors) => interceptors(),
              required(:callbacks) => %{String.t() => [Aspects.callbacks()]},
              optional(:outgoing) => (SdmapSdk.Link.t() -> [SdmapSdk.Link.t()]),
              optional(:proceeds) => proceeds(),
              optional(:object) => (String.t(), String.t() -> SdmapReach.Passing.at())
            }

  @typedoc """
  The methods that calls may be dispatched to: a map from `{caller id,
  called id}` to the methods with code that the call may reach, for each
  `calls` link marked `dispatch: true` to an extension point (an
  abstract method, or one that other methods override); empty for an
  abstract method that nothing in the map implements.
  """
  @type dispatches :: %{{String.t(), String.t()} => [SdmapSdk.Element.t()]}

  @typedoc """
  The contracts each method uses: a map from a method's id to the
  contracts it requests or publishes to, each with whether its messages
  are asynchronous, the methods that offer it, and the ids of those that
  receive a message synchronously (all of them for a request), the
  clients the calls go through (`clients` of the links, sorted), the
  applications in which the method uses another contract instead
  (`others`, see `SdmapReach.others/2`), and where the use stands in the
  code of the method: behind how many of its calls, as `calls/1` orders
  them (`at`, see `SdmapReach.Order.in_order/3`). The uses of a method are
  sorted by that, then by the name and id of the contract.
  """
  @type crossings :: %{
          String.t() => [
            %{
              contract: SdmapSdk.Element.t(),
              async: boolean(),
              handlers: [SdmapSdk.Element.t()],
              synchronous: MapSet.t(String.t()),
              clients: [String.t()],
              others: [String.t()],
              at: non_neg_integer()
            }
          ]
        }

  # Realization links followed from the calling side, with whether the
  # message is asynchronous, and the links of the side that offers.
  @uses %{"requests" => false, "publishes" => true}
  @offers ~w(exposes listens)

  @doc "The maximum number of messages in one diagram."
  @spec max_messages() :: pos_integer()
  def max_messages, do: @max_messages

  @doc """
  The calls of each method, in order: a map from a method's id to the ids
  of the methods it calls.
  """
  @spec calls([SdmapSdk.Link.t()]) :: %{String.t() => [String.t()]}
  def calls(links) do
    links
    |> Enum.filter(&(&1.type == "calls"))
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, list} ->
      {from, list |> Enum.sort_by(&call_order/1) |> Enum.map(& &1.to)}
    end)
  end

  defp call_order(%{attributes: %{"order" => n}, to: to}) when is_integer(n), do: {0, n, to}
  defp call_order(%{to: to}), do: {1, 0, to}

  @doc """
  The methods that calls marked `dispatch: true` of the whole map may
  reach, by key and id. `targets` is what the calls of the map run, if the
  caller has it.
  """
  @spec dispatches([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil) ::
          dispatches()
  def dispatches(elements, links, targets \\ nil) do
    by_id = Map.new(elements, &{&1.id, &1})
    targets = targets || CallTargets.find(elements, links)
    implementations = CallTargets.implementations(targets, by_id)
    dispatches(links, by_id, implementations, CallTargets.methods(targets, by_id))
  end

  @doc """
  The same for a part of the map: `reached` has the methods that a call
  reaches where the map tells (see `SdmapReach.CallTargets.methods/2`). Any
  other call may reach all `implementations` of the called method (see
  `SdmapReach.Dispatch.implementations/2`).
  """
  @spec dispatches(
          [SdmapSdk.Link.t()],
          %{String.t() => SdmapSdk.Element.t()},
          %{String.t() => [SdmapSdk.Element.t()]},
          dispatches()
        ) :: dispatches()
  def dispatches(links, by_id, implementations, reached) do
    for l <- links,
        l.type == "calls" and Map.get(l.attributes, "dispatch") == true,
        methods = reached[{l.from, l.to}] || dispatch_targets(l.to, implementations, by_id),
        methods != nil,
        into: %{},
        do: {{l.from, l.to}, methods}
  end

  # The methods a dispatched call of `id` may reach, if it is an extension
  # point; nil otherwise.
  defp dispatch_targets(id, implementations, by_id) do
    case {implementations[id], by_id[id]} do
      {nil, %SdmapSdk.Element{} = called} ->
        if abstract?(called) and not inherited?(called), do: [], else: nil

      {methods, _called} ->
        methods
    end
  end

  # A method without code in the map: abstract, or inherited from a
  # library type (attribute `inherited`), whose code is not in the map.
  defp abstract?(element),
    do: "abstract" in Map.get(element.attributes, "access", []) or inherited?(element)

  defp inherited?(element), do: Map.has_key?(element.attributes, "inherited")

  @doc """
  The entry points of the map, sorted by the name and id of the entry
  element, then the id of the method. Only the map's exposed contracts
  are entries (see `SdmapSpec.Contract.exposed/2`): the public Java API only
  if the map has no other contracts.
  """
  @spec entry_points([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: [entry()]
  def entry_points(elements, links) do
    exposed =
      elements
      |> Enum.filter(&(&1.type in ~w(operation channel trigger)))
      |> SdmapSpec.Contract.exposed(&get_in(&1.attributes, ["contract", "technology"]))
      |> MapSet.new(& &1.id)

    by_id =
      for e <- elements,
          MapSet.member?(exposed, e.id) or e.type == "function",
          into: %{},
          do: {e.id, e}

    for l <- links,
        {element_id, method_id} <- entry_ends(l),
        element = by_id[element_id],
        method = by_id[method_id],
        element != nil and method != nil and method.type == "function" do
      %{
        element: element,
        method: method,
        calls: Map.get(l.attributes, "calls"),
        beans: Map.get(l.attributes, "beans")
      }
    end
    |> Enum.uniq_by(&{&1.element.id, &1.method.id})
    |> Enum.sort_by(&{&1.element.name, &1.element.id, &1.method.id})
  end

  defp entry_ends(%{type: type, from: method, to: element})
       when type in ["exposes", "listens", "handles"],
       do: [{element, method}]

  defp entry_ends(_link), do: []

  @doc """
  The contracts that methods use and the methods on the other side: for
  each method that `requests` an operation or `publishes` to a channel,
  the contract (sorted by name and id) and the methods that `exposes` or
  `listens` on a contract with the same contract id (sorted by key and
  id). A message is asynchronous unless a handler's `listens` link has
  `synchronous: true`. Each use stands where the code of the method has
  it among its calls (`at`, see `t:crossings/0`): at the end, if the map
  does not say where.
  """
  @spec crossings([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: crossings()
  def crossings(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})
    contract_id = fn e -> get_in(e.attributes, ["contract", "id"]) || e.id end

    offered =
      for l <- links,
          l.type in @offers,
          contract = by_id[l.to],
          method = by_id[l.from],
          contract != nil and method != nil and method.type == "function",
          reduce: %{} do
        acc -> Map.update(acc, contract_id.(contract), [method], &[method | &1])
      end

    synchronous = synchronous_listeners(links, by_id, contract_id)

    used =
      for l <- links,
          Map.has_key?(@uses, l.type),
          contract = by_id[l.to],
          by_id[l.from] != nil and contract != nil,
          do: {l, contract}

    steps = Enum.group_by(used, fn {l, _contract} -> l.from end)
    places = places(links, steps, by_id)

    for {l, contract} <- used, reduce: %{} do
      acc ->
        handlers =
          offered
          |> Map.get(contract_id.(contract), [])
          |> Enum.uniq()
          |> Enum.sort_by(&{&1.key, &1.id})

        listening = Map.get(synchronous, contract_id.(contract), MapSet.new())

        use =
          contract
          |> crossing(@uses[l.type], handlers, listening)
          |> Map.put(:clients, Map.get(l.attributes, "clients", []))
          |> Map.put(:others, SdmapReach.others(steps[l.from], contract))
          |> Map.put(:at, places[l])

        Map.update(acc, l.from, [use], &[use | &1])
    end
    |> Map.new(fn {from, uses} ->
      {from, uses |> merge_clients() |> Enum.sort_by(&{&1.at, &1.contract.name, &1.contract.id})}
    end)
  end

  # Uses of one contract alike, but for their clients, are one, with all
  # of their clients, at the first of their places.
  defp merge_clients(uses) do
    uses
    |> Enum.group_by(&Map.drop(&1, [:clients, :at]))
    |> Enum.map(fn {use, list} ->
      clients = list |> Enum.flat_map(& &1.clients) |> Enum.uniq() |> Enum.sort()
      Map.merge(use, %{clients: clients, at: list |> Enum.map(& &1.at) |> Enum.min()})
    end)
  end

  # Where each use stands in the code of its method (the specification's
  # "The order within a method"): behind the last of the method's calls,
  # as `calls/1` orders them, that the code makes before it.
  defp places(links, steps, by_id) do
    calls =
      links
      |> Enum.filter(&(&1.type == "calls" and is_map_key(steps, &1.from)))
      |> Enum.group_by(& &1.from)

    key = fn id -> with %{key: key} <- by_id[id], do: key end

    for {from, uses} <- steps, reduce: %{} do
      places ->
        calls = calls |> Map.get(from, []) |> Enum.sort_by(&call_order/1)
        rank = calls |> Enum.with_index(1) |> Map.new()
        uses = Enum.sort_by(uses, fn {_l, contract} -> {contract.name, contract.id} end)

        (Enum.map(calls, &{&1}) ++ Enum.map(uses, fn {l, _contract} -> {l} end))
        |> SdmapReach.Order.in_order(by_id[from].attributes["control_flow"], key)
        |> Enum.reduce({places, 0}, fn
          {%{type: "calls"} = l}, {places, at} -> {places, max(at, rank[l])}
          {l}, {places, at} -> {Map.put(places, l, at), at}
        end)
        |> elem(0)
    end
  end

  # The methods that listen synchronously, by contract id.
  defp synchronous_listeners(links, by_id, contract_id) do
    for l <- links,
        l.type == "listens" and l.attributes["synchronous"] == true,
        contract = by_id[l.to],
        contract != nil,
        reduce: %{} do
      acc ->
        Map.update(acc, contract_id.(contract), MapSet.new([l.from]), &MapSet.put(&1, l.from))
    end
  end

  # A request reaches every handler synchronously; a message only those
  # that listen synchronously, and it is asynchronous if there is none.
  defp crossing(contract, message?, handlers, listening) do
    ids = MapSet.new(handlers, & &1.id)
    sync = if message?, do: MapSet.intersection(ids, listening), else: ids

    %{
      contract: contract,
      async: message? and MapSet.size(sync) == 0,
      handlers: handlers,
      synchronous: sync
    }
  end

  @doc """
  The cross-cutting behaviour of a map, for `mermaid/8`: what intercepts
  its methods and contracts (the `intercepts` links that apply to an id,
  from the outside in, `SdmapSdk.Aspect.Index.interceptors/2`) and the
  callbacks round accesses through the life of entity objects
  (`SdmapUml.Aspects.callbacks/2`), or `nil` if the map has no `intercepts`
  links. `targets` is what the calls of the map run, if the caller has it.
  """
  @spec aspects([SdmapSdk.Element.t()], [SdmapSdk.Link.t()], CallTargets.t() | nil) ::
          aspects() | nil
  def aspects(elements, links, targets \\ nil) do
    if Enum.any?(links, &(&1.type == "intercepts")) do
      by_id = Map.new(elements, &{&1.id, &1})
      index = Index.new(by_id, links)
      intercepts_to = links |> Enum.filter(&(&1.type == "intercepts")) |> Enum.group_by(& &1.to)

      access = %{
        element: &Map.get(by_id, &1),
        intercepts_to: &Map.get(intercepts_to, &1, []),
        represented_by: &Map.get(index.represented_by, &1, [])
      }

      %{
        interceptors: &Index.interceptors(index, &1),
        callbacks: Aspects.callbacks(by_id, links),
        outgoing: &Index.outgoing(access, &1),
        proceeds: proceeds(elements, links),
        object: CallTargets.object(targets || CallTargets.find(elements, links), by_id)
      }
    end
  end

  @doc "Where the methods among `elements` go on to what they intercept."
  @spec proceeds([SdmapSdk.Element.t()], [SdmapSdk.Link.t()]) :: proceeds()
  def proceeds(elements, links) do
    marked =
      for %{attributes: %{"steps" => _}} = e <- elements,
          node = SdmapReach.Order.proceeds(e.attributes),
          into: %{},
          do: {e.id, {e, node}}

    links = links |> Enum.filter(&is_map_key(marked, &1.from)) |> Enum.group_by(& &1.from)
    called = for {_, ls} <- links, l <- ls, into: MapSet.new(), do: l.to
    keys = for e <- elements, e.id in called, into: %{}, do: {e.id, e.key}

    Map.new(marked, fn {id, {method, node}} ->
      {calls, others} = links |> Map.get(id, []) |> Enum.split_with(&(&1.type == "calls"))
      steps = Enum.map(Enum.sort_by(calls, &call_order/1), &{&1})
      rank = steps |> Enum.with_index(1) |> Map.new()

      before =
        (steps ++ Enum.map(others, &{&1}) ++ [{{:node, node}}])
        |> SdmapReach.Order.in_order(method.attributes["control_flow"], &keys[&1])
        |> Enum.take_while(&(&1 != {{:node, node}}))

      at = before |> Enum.map(&Map.get(rank, &1, 0)) |> Enum.max(fn -> 0 end)
      calls = for {{l}, n} <- rank, into: %{}, do: {keys[l.to], {l.to, n}}
      again = method.attributes |> SdmapReach.Order.behind() |> again(calls, at)
      {id, {at, MapSet.new(before, fn {l} -> l.to end), again, line(method, node)}}
    end)
  end

  defp line(%{attributes: %{"control_flow" => %{"nodes" => nodes}}}, i),
    do: Enum.at(nodes, i)["line"]

  @doc """
  Whether a method follows a link ahead of the place where it goes on to
  what it intercepts (its entry in `t:proceeds/0`), behind it, or both.
  """
  @spec sides(tuple(), SdmapSdk.Link.t()) :: [:ahead | :behind]
  def sides({_at, before, again, line}, %{to: to} = link) do
    cond do
      to not in before -> [:behind]
      Enum.any?(again, fn {_n, ids} -> to in ids end) or below?(link, line) -> [:ahead, :behind]
      true -> [:ahead]
    end
  end

  # A call is placed by its nodes, any other link by its lines.
  defp below?(%{type: type, attributes: %{"lines" => lines}}, line)
       when type != "calls" and is_integer(line),
       do: Enum.any?(lines, &(&1 > line))

  defp below?(_link, _line), do: false

  # The calls among the first `at` that the code makes again, among the
  # methods `behind`, each behind the later call before it.
  defp again(behind, calls, at) do
    behind
    |> Enum.flat_map(&List.wrap(calls[&1]))
    |> Enum.map_reduce(at, fn
      {to, n}, last when n <= at -> {{last, to}, last}
      {_to, n}, last -> {nil, max(last, n)}
    end)
    |> elem(0)
    |> Enum.reject(&is_nil/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc """
  The calls of a method, as `calls/1` gives them, with `:proceed` where
  it goes on to what it intercepts (its entry in `t:proceeds/0`, or `nil`),
  and `{:again, id}` for a call that it makes before and behind that.
  """
  @spec with_proceed([String.t()], tuple() | nil) :: [
          String.t() | :proceed | {:again, String.t()}
        ]
  def with_proceed(calls, nil), do: calls

  def with_proceed(calls, {at, _contracts, again, _line}) do
    {before, later} = Enum.split(calls, at)
    repeated = fn n -> for id <- Map.get(again, n, []), do: {:again, id} end

    behind =
      later |> Enum.with_index(at + 1) |> Enum.flat_map(fn {id, n} -> [id | repeated.(n)] end)

    before ++ [:proceed | repeated.(at)] ++ behind
  end

  defp proceeds_of(%{proceeds: proceeds}, id), do: proceeds[id]
  defp proceeds_of(_interceptors, _id), do: nil

  defp interceptors(%{interceptors: interceptors}), do: interceptors
  defp interceptors(interceptors) when is_function(interceptors, 1), do: interceptors

  defp callbacks_of(%{callbacks: callbacks}, id), do: Map.get(callbacks, id, [])
  defp callbacks_of(_interceptors, _id), do: []

  # What a call to a contract passes as it leaves code: what intercepts
  # its clients, then what intercepts the contract with `side: "out"`.
  defp outgoing(%{outgoing: outgoing}, use),
    do:
      outgoing.(%SdmapSdk.Link{
        type: "requests",
        from: "",
        to: use.contract.id,
        attributes:
          case Map.get(use, :clients, []) do
            [] -> %{}
            clients -> %{"clients" => clients}
          end
      })

  defp outgoing(_interceptors, _use), do: []

  @doc """
  The calls below a method, `depth` levels deep, with lambda bodies
  inlined and recursion cut. `by_id` maps element ids to elements, `calls`
  is the result of `calls/1`, `crossings` of `crossings/2` and
  `dispatches` of `dispatches/3` and `builders` of
  `SdmapUml.Prepare.builders/1`.
  """
  @spec tree(
          SdmapSdk.Element.t(),
          non_neg_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders()
        ) :: [call()]
  def tree(method, depth, by_id, calls, crossings \\ %{}, dispatches \\ %{}, builders \\ %{}),
    do:
      method
      |> cut_tree(depth, by_id, graph(method, calls, crossings, dispatches, builders, nil))
      |> elem(0)

  # What the expansion reads, and the application the chain is in: that
  # of the element it starts from, then that of each contract it crosses.
  # Code that several applications share is in the map once and uses the
  # contract of each; in one of them it uses only that one's (`others` of
  # a use, rule 9 of following a chain).
  defp graph(start, calls, crossings, dispatches, builders, aspects),
    do: {calls, crossings, dispatches, builders, aspects, start.source}

  # The tree and whether calls were left out to stay within the maximum.
  defp cut_tree(method, depth, by_id, graph) do
    {tree, count} = expand(method.id, depth, [method.id], by_id, graph, 0)
    {tree, count > @max_messages}
  end

  defp expand(_id, 0, _path, _by_id, _graph, count), do: {[], count}

  defp expand(
         id,
         depth,
         path,
         by_id,
         {calls, crossings, _dispatches, _builders, aspects, home} = graph,
         count
       ) do
    uses = crossings |> Map.get(id, []) |> Enum.reject(&(home in &1.others))
    proceeds = proceeds_of(aspects, id)

    # Each use behind the calls that the code makes before it.
    {_done, rest, state} =
      calls
      |> Map.get(id, [])
      |> with_proceed(proceeds)
      |> Enum.reduce({0, uses, {[], count}}, fn
        :proceed, {done, uses, state} ->
          {here, later} = Enum.split_with(uses, &before_place?(&1, proceeds))
          {acc, count} = Enum.reduce(here, state, &cross(&1, depth, path, by_id, graph, &2))
          {done, later, {proceed(acc), count}}

        to, {done, uses, state} ->
          {here, later} = Enum.split_while(uses, &(&1.at <= done))
          state = Enum.reduce(here, state, &cross(&1, depth, path, by_id, graph, &2))
          {to, done} = if is_tuple(to), do: {elem(to, 1), done}, else: {to, done + 1}
          {done, later, expand_call(to, id, depth, path, by_id, graph, state)}
      end)

    {acc, count} = Enum.reduce(rest, state, &cross(&1, depth, path, by_id, graph, &2))
    {Enum.reverse(acc), count}
  end

  # Whether a use of a contract stands before the place where its method
  # goes on to what it intercepts.
  defp before_place?(use, {at, contracts, _again, _line}),
    do: use.at < at or (use.at == at and use.contract.id in contracts)

  # The place where a method goes on, put before what is in acc (which is
  # in reverse order), unless a method that it calls goes on for it.
  defp proceed(acc), do: if(proceed?(acc), do: acc, else: [%{proceed: true} | acc])

  # Whether the calls hold the place where code goes on.
  defp proceed?(calls) do
    Enum.any?(calls, fn
      %{proceed: true} -> true
      %{alternatives: calls} -> proceed?(calls)
      %{calls: calls} -> proceed?(calls)
      _ -> false
    end)
  end

  # The use of a contract, with the methods on the other side, put before
  # what is in acc (which is in reverse order).
  defp cross(_use, _depth, _path, _by_id, _graph, {acc, count}) when count >= @max_messages,
    do: {acc, @max_messages + 1}

  defp cross(use, depth, path, by_id, graph, {acc, count}) do
    behind = put_elem(graph, 5, use.contract.source)
    {handlers, count} = handle(use.handlers, depth, path, by_id, behind, count + 1)
    {frames, count} = leaving(use, depth, path, by_id, graph, count)

    crossed =
      %{
        contract: use.contract,
        async: use.async,
        synchronous: use.synchronous,
        calls: handlers
      }
      |> with_frames(frames)

    {[crossed | acc], count}
  end

  # The frames round a call that leaves code (see `outgoing/2`).
  defp leaving(_use, _depth, _path, _by_id, {_, _, _, _, nil, _}, count), do: {[], count}

  defp leaving(use, depth, path, by_id, {_, _, _, _, aspects, _} = graph, count) do
    # The clients' frames are outside those of the contract, whatever
    # their stages.
    {contract, clients} =
      aspects |> outgoing(use) |> Enum.split_with(&Map.has_key?(&1.attributes, "side"))

    {outer, count} = frames(clients, depth, path, by_id, graph, count)
    {inner, count} = frames(contract, depth, path, by_id, graph, count)
    {outer ++ inner, count}
  end

  defp with_frames(node, []), do: node
  defp with_frames(node, frames), do: Map.put(node, :frames, frames)

  # The methods on the other side of a contract, each like a call.
  defp handle(handlers, depth, path, by_id, graph, count) do
    handlers
    |> Enum.reduce({[], count}, fn target, {acc, count} ->
      cond do
        count >= @max_messages ->
          {acc, @max_messages + 1}

        target.id in path ->
          {[%{method: target, recursion: true, calls: []} | acc], count + 1}

        true ->
          {below, count2} =
            expand(target.id, depth - 1, [target.id | path], by_id, graph, count + 1)

          {node, count2} =
            framed(
              %{method: target, recursion: false, calls: below},
              nil,
              depth,
              path,
              by_id,
              graph,
              count2
            )

          {[node | acc], count2}
      end
    end)
    |> then(fn {acc, count} -> {Enum.reverse(acc), count} end)
  end

  # The call of `to` from the method `id`, put before what is in acc
  # (which is in reverse order).
  defp expand_call(
         to,
         id,
         depth,
         path,
         by_id,
         {_calls, crossings, dispatches, builders, _, _} = graph,
         {acc, count}
       ) do
    called = by_id[to]
    prepared = called && SdmapUml.Prepare.step(called.key, builders)

    case {Map.get(dispatches, {id, to}), called} do
      _ when prepared != nil ->
        prepare(prepared, acc, count)

      # An abstract method that requests or publishes itself, such as
      # of a declarative client: its use is the call's, so it costs no
      # level of depth.
      {[], _called} when is_map_key(crossings, to) ->
        call(to, depth + 1, path, by_id, graph, acc, count)

      {methods, %SdmapSdk.Element{} = called} when is_list(methods) and count < @max_messages ->
        {node, count} = dispatched(methods, called, depth, path, by_id, graph, count + 1)
        {[node | acc], count}

      _ ->
        call(to, depth, path, by_id, graph, acc, count)
    end
  end

  # A call that prepares a message joins the step of the call before it,
  # if that prepares one too.
  defp prepare(prepared, [%{prepare: before} | acc], count),
    do: {[%{prepare: SdmapUml.Prepare.join(before, [prepared])} | acc], count}

  defp prepare(_prepared, acc, count) when count >= @max_messages,
    do: {acc, @max_messages + 1}

  defp prepare(prepared, acc, count), do: {[%{prepare: [prepared]} | acc], count + 1}

  # One alternative for each method a dispatched call may reach: a call
  # of it, or the calls that the body of a lambda makes, which are not
  # alternatives of their own.
  defp alternatives(methods, depth, path, by_id, graph, count) do
    {acc, count} =
      Enum.reduce(methods, {[], count}, fn method, {acc, count} ->
        if synthetic?(method) and method.id not in path and count < @max_messages do
          {calls, count} = expand(method.id, depth, [method.id | path], by_id, graph, count)
          {[%{body: method, calls: calls} | acc], count}
        else
          call(method.id, depth, path, by_id, graph, acc, count)
        end
      end)

    {Enum.reverse(acc), count}
  end

  # The call of a method, put before the calls in acc (which are in
  # reverse order).
  defp call(to, depth, path, by_id, graph, acc, count) do
    target = by_id[to]

    cond do
      target == nil ->
        {acc, count}

      # One more than the maximum marks a cut tree.
      count >= @max_messages ->
        {acc, @max_messages + 1}

      synthetic?(target) and to not in path ->
        {inner, count} = expand(to, depth, [to | path], by_id, graph, count)
        {Enum.reverse(inner, acc), count}

      synthetic?(target) ->
        {acc, count}

      to in path ->
        {[%{method: target, recursion: true, calls: []} | acc], count + 1}

      true ->
        {below, count2} = expand(to, depth - 1, [to | path], by_id, graph, count + 1)
        caller = by_id[hd(path)]
        node = %{method: target, recursion: false, calls: below}
        {node, count2} = framed(node, caller, depth, path, by_id, graph, count2)
        {[node | acc], count2}
    end
  end

  # The frames of what intercepts a call of node.method from caller (nil
  # when not called from code), with the calls of the code that does.
  defp framed(node, _caller, _depth, _path, _by_id, {_, _, _, _, nil, _}, count),
    do: {node, count}

  defp framed(node, caller, depth, path, by_id, {_, _, _, _, aspects, _} = graph, count) do
    callee_class = class_id(node.method, by_id)
    caller_class = caller && class_id(caller, by_id)

    links =
      node.method.id
      |> interceptors(aspects).()
      |> Passing.through(object(aspects, caller, node.method), caller_class, callee_class)

    callbacks = callbacks_of(aspects, node.method.id)

    if links == [] and callbacks == [] do
      {node, count}
    else
      {_links, runs} = Index.runs(links)
      {node, count} = if runs == :never, do: stopped(node, count), else: {node, count}
      {frames, count} = frames(links, depth, path, by_id, graph, count)
      {inner, count} = callback_frames(callbacks, depth, path, by_id, graph, count)

      {Map.merge(node, %{frames: frames ++ inner, async: async?(links, by_id), runs: runs}),
       count}
    end
  end

  defp object(%{object: object}, %Element{id: from}, %Element{id: to}), do: object.(from, to)
  defp object(_aspects, _caller, _method), do: nil

  # A call that never runs, without the calls below it.
  defp stopped(node, count), do: {%{node | calls: []}, count - size(node.calls)}

  # A dispatched call: one alternative per method it may reach, framed by
  # the callbacks of the called method.
  defp dispatched(methods, called, depth, path, by_id, graph, count) do
    {alternatives, count} = alternatives(methods, depth, path, by_id, graph, count)
    {frames, count} = called_callbacks(called, depth, path, by_id, graph, count)
    node = %{alternatives: alternatives, called: called}
    {if(frames == [], do: node, else: Map.put(node, :frames, frames)), count}
  end

  # The callback frames round a dispatched call, such as of a repository
  # method that a framework implements.
  defp called_callbacks(_called, _depth, _path, _by_id, {_, _, _, _, nil, _}, count),
    do: {[], count}

  defp called_callbacks(called, depth, path, by_id, {_, _, _, _, aspects, _} = graph, count),
    do: callback_frames(callbacks_of(aspects, called.id), depth, path, by_id, graph, count)

  # Frames of the callbacks round a call, inside those of what intercepts
  # it: the entities and events, with the callbacks that a framework
  # provides and their phases, then the calls of the callback methods.
  defp callback_frames(callbacks, depth, path, by_id, graph, count) do
    Enum.map_reduce(callbacks, count, fn cb, count ->
      {before, count} = advice(ids(cb.before), depth, path, by_id, graph, count)
      {later, count} = advice(ids(cb.after), depth, path, by_id, graph, count)

      framework =
        for e <- cb.before ++ cb.after,
            match?([_, "framework", _], e.json),
            do: hd(e.json) <> " " <> Aspects.phase(e.link.attributes)

      note = Enum.join([cb.label, Enum.join(cb.events, ", ") | framework], " · ")
      {%{note: note, before: before, after: later}, count}
    end)
  end

  # Frames of intercepts links, from the outside in, each with the calls of
  # the advice methods it holds.
  defp frames(links, depth, path, by_id, graph, count) do
    links
    |> Enum.map(&Aspects.entry(&1, by_id))
    |> Aspects.frames()
    |> Enum.map_reduce(count, fn %{json: [label, _, detail]} = frame, count ->
      {before, later} = Aspects.code(frame)
      {before, count} = advice(before, depth, path, by_id, graph, count)
      {later, count} = advice(later, depth, path, by_id, graph, count)
      {%{note: label <> " " <> detail, before: before, after: later}, count}
    end)
  end

  defp ids(entries), do: Enum.map(entries, & &1.link.from)

  # The calls of the advice methods among the code with these ids.
  defp advice(ids, depth, path, by_id, graph, count) do
    {acc, count} =
      ids
      |> Enum.map(&by_id[&1])
      |> Enum.filter(&match?(%Element{type: "function"}, &1))
      |> Enum.reduce({[], count}, &advise(&1, depth, path, by_id, graph, &2))

    {Enum.reverse(acc), count}
  end

  defp advise(_method, _depth, _path, _by_id, _graph, {acc, count})
       when count >= @max_messages,
       do: {acc, @max_messages + 1}

  defp advise(%Element{id: id} = m, depth, path, by_id, graph, {acc, count}) do
    if id in path do
      {[%{method: m, recursion: true, calls: []} | acc], count + 1}
    else
      {below, count} = expand(id, depth - 1, [id | path], by_id, graph, count + 1)
      {[%{method: m, recursion: false, calls: below} | acc], count}
    end
  end

  # Whether a framework runs the call asynchronously (concern `async`).
  defp async?(links, by_id) do
    Enum.any?(links, fn l ->
      case by_id[l.from] do
        %{attributes: %{"aspect" => %{"concerns" => concerns}}} = code when is_list(concerns) ->
          Aspects.framework?(code) and "async" in concerns

        _ ->
          false
      end
    end)
  end

  # The id of the class a method belongs to, or nil.
  defp class_id(method, by_id) do
    case by_id[method.parent] do
      %{type: "unit", id: id} -> id
      _ -> nil
    end
  end

  defp synthetic?(element), do: "synthetic" in Map.get(element.attributes, "access", [])

  @doc "The number of messages below the entry message in a tree."
  @spec size([call()]) :: non_neg_integer()
  def size(tree) do
    Enum.reduce(tree, 0, fn
      %{alternatives: calls} = alt, acc -> acc + 1 + size(calls) + framed_size(alt)
      %{body: _, calls: calls}, acc -> acc + size(calls)
      %{prepare: _}, acc -> acc + 1
      %{proceed: true}, acc -> acc
      call, acc -> acc + 1 + size(call.calls) + framed_size(call)
    end)
  end

  defp framed_size(call) do
    call |> Map.get(:frames, []) |> Enum.reduce(0, &(&2 + size(&1.before) + size(&1.after)))
  end

  @doc """
  The Mermaid `sequenceDiagram` of an entry point, `depth` levels deep,
  with the frames of `aspects` (see `aspects/2`), if given.
  Names are written as entity codes (see `SdmapUml.Mermaid.escape/1`).
  """
  @spec mermaid(
          entry(),
          pos_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders(),
          aspects() | nil
        ) :: String.t()
  def mermaid(
        %{element: element, method: method} = entry,
        depth,
        by_id,
        calls,
        crossings \\ %{},
        dispatches \\ %{},
        builders \\ %{},
        aspects \\ nil
      ) do
    graph = graph(element, calls, crossings, dispatches, builders, aspects)
    graph = entry_graph(graph, entry)
    {tree, cut?} = cut_tree(method, depth, by_id, graph)
    {entry_frames, runs} = entry_frames(entry, depth, by_id, graph)
    {tree, cut?} = if runs == :never, do: {[], false}, else: {tree, cut?}
    first = class_of(method, by_id)

    lifelines =
      lifelines([first | around(entry_frames, classes(tree, by_id), &classes(&1, by_id))])

    ids = lifelines |> Enum.with_index() |> Map.new(fn {c, i} -> {c, "p#{i + 1}"} end)

    lines =
      [
        "sequenceDiagram",
        "  %% Calls in the order of the code: branches and loops are not shown.",
        "  participant p0 as #{label(lifeline(element))}"
      ] ++
        Enum.map(lifelines, &"  participant #{ids[&1]} as #{label(name_of(&1, by_id))}") ++
        frame_lines(
          entry_frames,
          "p0",
          first,
          ids,
          by_id,
          [
            "  p0->>#{ids[first]}: #{label(Signature.label(method) <> Aspects.mark(runs))}"
            | messages(tree, first, ids, by_id)
          ]
        ) ++
        if(cut?,
          do: ["  Note over #{ids[first]}: more calls not shown"],
          else: []
        )

    lines |> Enum.reject(&(&1 == :proceed)) |> Enum.map_join(&(&1 <> "\n"))
  end

  @doc """
  The methods that the diagram of `mermaid/8` sends messages to, in the
  order of their first message, the entry method first; each once.
  """
  @spec methods(
          entry(),
          pos_integer(),
          map(),
          map(),
          crossings(),
          dispatches(),
          SdmapUml.Prepare.builders(),
          aspects() | nil
        ) :: [SdmapSdk.Element.t()]
  def methods(
        %{element: element, method: method} = entry,
        depth,
        by_id,
        calls,
        crossings \\ %{},
        dispatches \\ %{},
        builders \\ %{},
        aspects \\ nil
      ) do
    graph = graph(element, calls, crossings, dispatches, builders, aspects)
    graph = entry_graph(graph, entry)
    {tree, _cut?} = cut_tree(method, depth, by_id, graph)
    {entry_frames, runs} = entry_frames(entry, depth, by_id, graph)
    tree = if runs == :never, do: [], else: tree

    [method | called([%{method: method, calls: tree, frames: entry_frames}])]
    |> Enum.reject(&(&1 == :proceed))
    |> Enum.uniq_by(& &1.id)
  end

  # Of an entry whose link names the calls that serve it, each method it
  # names makes only these, and a dispatched call reaches only the methods
  # named, or all where the names hold none of them.
  defp entry_graph({calls, crossings, dispatches, builders, aspects, home}, %{calls: only})
       when is_map(only) do
    dispatches =
      for {{from, _} = at, methods} <- dispatches, into: %{} do
        named = Enum.filter(methods, &(&1.id in Map.get(only, from, [])))
        {at, if(named == [], do: methods, else: named)}
      end

    calls =
      Enum.reduce(only, calls, fn {id, named}, calls ->
        serves? = fn to ->
          to in named or Enum.any?(Map.get(dispatches, {id, to}, []), &(&1.id in named))
        end

        Map.update(calls, id, [], &Enum.filter(&1, serves?))
      end)

    {calls, crossings, dispatches, builders, aspects, home}
  end

  defp entry_graph(graph, _entry), do: graph

  # The frames round the whole diagram: what intercepts the entry method
  # and the entry element (with side "in"), and whether they let it run.
  defp entry_frames(_entry, _depth, _by_id, {_, _, _, _, nil, _}), do: {[], :always}

  defp entry_frames(%{method: method} = entry, depth, by_id, {_, _, _, _, aspects, _} = graph) do
    interceptors = interceptors(aspects)

    contract =
      entry.element.id |> interceptors.() |> Enum.filter(&(&1.attributes["side"] == "in"))

    at = Passing.entered(entry[:beans])

    links =
      Passing.through(interceptors.(method.id), at, nil, class_id(method, by_id)) ++ contract

    {_links, runs} = Index.runs(links)
    {frames, _} = frames(links, depth, [method.id], by_id, graph, 0)
    {frames, runs}
  end

  defp called(tree) do
    Enum.flat_map(tree, fn
      %{alternatives: calls} = alt ->
        frames = Map.get(alt, :frames, [])

        around(frames, called(calls), &called/1)

      %{body: _, calls: calls} ->
        called(calls)

      %{prepare: _} ->
        []

      %{proceed: true} ->
        [:proceed]

      %{contract: _} = use ->
        frames = Map.get(use, :frames, [])

        around(frames, called(use.calls), &called/1)

      call ->
        frames = Map.get(call, :frames, [])

        around(frames, [call.method | called(call.calls)], &called/1)
    end)
  end

  # What is there of the frames round `inner`, the first outermost: what
  # `items` gives for the calls of the code that intercepts, and `inner`
  # where that code goes on (`:proceed`), or else behind the calls before.
  defp around(frames, inner, items) do
    List.foldr(frames, inner, fn frame, inner ->
      List.foldr(frame.before, inner ++ items.(frame.after), &proceeding(items.([&1]), &2))
    end)
  end

  defp proceeding(items, inner) do
    case Enum.split_while(items, &(&1 != :proceed)) do
      {before, [:proceed | later]} -> before ++ inner ++ later
      {before, []} -> before ++ inner
    end
  end

  defp messages(tree, from, ids, by_id, arrow \\ "->>") do
    Enum.flat_map(tree, fn
      %{alternatives: calls, called: called} = alt ->
        inner = alternatives_messages(calls, called, from, ids, by_id, arrow)
        frame_lines(Map.get(alt, :frames, []), ids[from], from, ids, by_id, inner)

      %{prepare: prepared} ->
        ["  Note over #{ids[from]}: #{label(SdmapUml.Prepare.label(prepared))}"]

      %{proceed: true} ->
        [:proceed]

      %{contract: contract} = use ->
        arrow = if use.async, do: "-)", else: "->>"
        line = "  #{ids[from]}#{arrow}#{ids[contract.id]}: #{label(contract.name)}"
        inner = [line | handled(use, contract, ids, by_id)]
        frame_lines(Map.get(use, :frames, []), ids[from], contract.id, ids, by_id, inner)

      call ->
        to = class_of(call.method, by_id)
        arrow = if Map.get(call, :async), do: "-)", else: arrow
        text = Signature.label(call.method) <> Aspects.mark(Map.get(call, :runs, :always))
        line = "  #{ids[from]}#{arrow}#{ids[to]}: #{label(text)}"

        inner =
          if call.recursion,
            do: [line, "  Note right of #{ids[to]}: recursion"],
            else: [line | messages(call.calls, to, ids, by_id)]

        frame_lines(Map.get(call, :frames, []), ids[from], to, ids, by_id, inner)
    end)
  end

  # Frames round lines, the first outermost: each a rect with a note over
  # the caller (a participant id) and the callee, and the messages to the code that runs.
  defp frame_lines(frames, from_id, to, ids, by_id, inner) do
    over =
      if from_id == ids[to], do: from_id, else: "#{from_id},#{ids[to]}"

    List.foldr(frames, inner, fn frame, inner ->
      ["  rect rgba(127, 127, 127, 0.12)", "  Note over #{over}: #{label(frame.note)}"] ++
        around([frame], inner, &advice_messages(&1, from_id, ids, by_id)) ++ ["  end"]
    end)
  end

  defp advice_messages(calls, from_id, ids, by_id) do
    Enum.flat_map(calls, fn call ->
      to = class_of(call.method, by_id)
      line = "  #{from_id}->>#{ids[to]}: #{label(Signature.label(call.method))}"

      if call.recursion,
        do: [line, "  Note right of #{ids[to]}: recursion"],
        else: [line | messages(call.calls, to, ids, by_id)]
    end)
  end

  # The messages from a contract to the methods that handle it.
  defp handled(use, contract, ids, by_id) do
    Enum.flat_map(use.calls, fn call ->
      arrow = if MapSet.member?(use.synchronous, call.method.id), do: "->>", else: "-)"
      messages([call], contract.id, ids, by_id, arrow)
    end)
  end

  # An alt fragment that names the called method, one alternative per
  # call, labelled with its class; a note if there is none.
  defp alternatives_messages([], called, from, ids, by_id, _arrow) do
    [
      "  alt #{Mermaid.escape_wrapped(called_name(called, by_id))}",
      "  Note over #{ids[from]}: no implementation in the map",
      "  end"
    ]
  end

  defp alternatives_messages(calls, called, from, ids, by_id, arrow) do
    calls
    |> Enum.with_index()
    |> Enum.flat_map(fn {call, i} ->
      # The calls of the body of a lambda are the caller's.
      {method, calls} =
        case call do
          %{body: body, calls: calls} -> {body, calls}
          call -> {call.method, [call]}
        end

      class = alternative(method, name_of(class_of(method, by_id), by_id))

      head =
        if i == 0,
          do: "  alt #{Mermaid.escape_wrapped(called_name(called, by_id) <> ": " <> class)}",
          else: "  else #{Mermaid.escape_wrapped(class)}"

      [head | messages(calls, from, ids, by_id, arrow)]
    end)
    |> noted(ids[from])
    |> Kernel.++(["  end"])
  end

  # Mermaid cannot place a frame without anything in it, such as of a lambda
  # that makes no calls, and then draws the rest of the diagram over it.
  defp noted(lines, from) do
    if Enum.all?(lines, &(is_binary(&1) and String.starts_with?(&1, ["  alt ", "  else "]))),
      do: lines ++ ["  Note over #{from}: makes no calls"],
      else: lines
  end

  @doc """
  The label of an alternative of a dispatched call: the name of the
  method's class; for the body of a lambda (a synthetic method, but no bridge, see
  `implementations/2`), the class, `λ` and the first line
  of its code, if its control flow has lines, such as `Client λ:12`, since
  a class may hold several lambdas.
  """
  @spec alternative(SdmapSdk.Element.t(), String.t()) :: String.t()
  def alternative(method, class) do
    nodes =
      case Map.get(method.attributes, "control_flow") do
        %{"nodes" => nodes} when is_list(nodes) -> nodes
        _ -> []
      end

    lines = for %{"line" => line} when is_integer(line) <- nodes, do: line

    cond do
      not lambda_body?(method) -> class
      lines == [] -> class <> " λ"
      true -> "#{class} λ:#{Enum.min(lines)}"
    end
  end

  defp lambda_body?(method),
    do: synthetic?(method) and "bridge" not in method.attributes["access"]

  # The called method of a dispatched call with its class, such as
  # `Greeting.greet()`.
  defp called_name(called, by_id) do
    case by_id[called.parent] do
      %{type: "unit"} = class -> class.name <> "." <> called.name
      _ -> called.name
    end
  end

  defp classes(tree, by_id) do
    Enum.flat_map(tree, fn
      %{alternatives: calls} = alt ->
        frames = Map.get(alt, :frames, [])

        around(frames, classes(calls, by_id), &classes(&1, by_id))

      %{body: _, calls: calls} ->
        classes(calls, by_id)

      %{prepare: _} ->
        []

      %{proceed: true} ->
        [:proceed]

      %{contract: contract} = use ->
        frames = Map.get(use, :frames, [])

        around(frames, [contract.id | classes(use.calls, by_id)], &classes(&1, by_id))

      call ->
        frames = Map.get(call, :frames, [])

        called = [class_of(call.method, by_id) | classes(call.calls, by_id)]
        around(frames, called, &classes(&1, by_id))
    end)
  end

  defp lifelines(classes), do: classes |> Enum.reject(&(&1 == :proceed)) |> Enum.uniq()

  # The class a method belongs to, or the method itself if its parent is
  # not in the map.
  defp class_of(method, by_id) do
    case by_id[method.parent] do
      %{type: "unit", id: id} -> id
      _ -> method.id
    end
  end

  defp name_of(id, by_id), do: lifeline(by_id[id])

  # The name of a lifeline: that of its element, and behind that of a
  # contract its technology, as the view with abstractions writes it, so
  # that a class and the event of its name differ.
  defp lifeline(%{name: name, attributes: %{"contract" => %{"technology" => technology}}})
       when is_binary(technology),
       do: "#{name} (#{technology})"

  defp lifeline(%{name: name}), do: name

  defp label(""), do: " "
  defp label(text), do: Mermaid.escape(text)
end
