# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Abstract do
  @moduledoc """
  The chain of a view with abstractions: from contract to contract, as
  `SdmapCore.Query.chain/4` describes with the option `abstract`.

  From a contract, the chain goes to the methods that offer it in the map;
  from a method, through all the code it calls (helpers, lambdas, other
  beans, by dispatch) to the contracts that code uses. Those uses are the
  next steps, in the order of the code; the methods in between are not
  steps. Where methods serve an entry in a branch of their own (its link
  names the calls that serve it, attribute `calls`), each method it names
  goes on only through these calls. A method that offers a contract carries the calls
  of its code that reach no contract as `calls` (at most five, then
  `"…"`). Each use carries:

    * `condition`: when it happens, from the `control_flow` of the methods
      on the way (`SdmapCore.Query.Flow`): `:always`, the conditions, or
      `nil` where the map cannot tell;
    * `after`: the calls of the method that come before it in the code and
      reach no contract themselves (at most five, then `"…"`);
    * `then`: the contract of an earlier use of the same method that runs
      before it on every path and is done by then, if there is one;
    * `while`: the contracts of earlier uses that may still run when it
      does, since the method starts them in parallel and has not waited for
      them yet (`SdmapReach.Concurrent`; at most five, then `"…"`).

  Reading a stored contract is a use too, though the plain chain does not
  follow `reads` (its role is `in`), so that a reader sees what a method
  takes in as well as what it gives out. A stored contract (`data`,
  `configuration`) ends the chain, unless code writes it and a trigger
  stands for data arriving there (`ends?` says whether one does): then the
  chain goes on to the code that handles the trigger. A contract
  that no method of the map offers ends it with `end: "no_provider"`.

  The functions passed in give the map: `next` the next steps of an
  element as the plain chain follows them, for a method with the steps
  along its `reads` links, in the order of its code
  (`SdmapCore.Query.Flow.in_order/3`), `ends?` whether the chain ends
  at a contract (`SdmapReach.ends?/2`), `element` an element by id, and
  `owner` the element that shows an element in the view (a bean for the
  methods of its class), and `label` the text that names a method in
  `after` and `calls` (its name, or for example its signature). Everything is sorted by the order of the code,
  then by key and id, so the result does not depend on the order of the
  map.
  """

  alias SdmapCore.Query.{Aspects, Flow}
  alias SdmapReach.Concurrent
  alias SdmapSdk.{Element, Link}

  @max_after 5
  @max_methods 400
  @whole_method ["reads", "writes", "requires"]

  @typedoc """
  What the chain needs of the map; see the module documentation. `home`
  is the application the chain is in at its start (rule 9), `next` gives
  the steps for a chain in an application, and `behind` the application
  at the code a link leads to from a contract (`SdmapReach.behind/4`).
  """
  @type map_access :: %{
          next: (Element.t(), SdmapReach.home() -> [{Link.t(), Element.t(), boolean()}]),
          home: SdmapReach.home(),
          behind: (Link.t(), SdmapReach.home() -> SdmapReach.home()),
          element: (String.t() -> Element.t() | nil),
          owner: (String.t() -> Element.t() | nil),
          label: (Element.t() -> String.t()),
          ends?: (Element.t() -> boolean())
        }

  @doc """
  The steps of the chain from `start`, depth first, at most `max` deep.
  Each step is a `t:SdmapCore.Query.step/0` with the fields `shown` (the
  element that shows the step's element in the view), `condition`,
  `after`, `then`, `while`, `end` and `calls` in addition.
  """
  @spec chain(Element.t(), map_access(), pos_integer()) :: [map()]
  def chain(start, access, max) do
    expanded = MapSet.new([{access.home, start.id}])

    if contract?(start) do
      offerers(start, 1, max, access, expanded) |> elem(0)
    else
      uses(start, 1, max, access, expanded) |> elem(0)
    end
  end

  # The methods that offer a contract, each followed by its uses in the
  # application it runs in there (`access.home` below it).
  defp offerers(_contract, depth, max, _access, expanded) when depth > max, do: {[], expanded}

  defp offerers(contract, depth, max, access, expanded) do
    access.next.(contract, access.home)
    |> Aspects.running()
    |> Enum.reduce({[], expanded}, fn {link, method, _dispatch}, {acc, expanded} ->
      access = %{access | home: access.behind.(link, access.home)}
      at = {access.home, method.id}

      if MapSet.member?(expanded, at) do
        {[step(depth, link, contract, method, access, %{seen: true}) | acc], expanded}
      else
        {below, expanded, calls} =
          uses(method, depth + 1, max, access, MapSet.put(expanded, at))

        step = step(depth, link, contract, method, access, %{calls: calls})
        {Enum.reverse(below, [step | acc]), expanded}
      end
    end)
    |> then(fn {acc, expanded} -> {Enum.reverse(acc), expanded} end)
  end

  # The contracts a method's code uses, each followed by what offers it.
  # Also the method's calls that reach no contract.
  defp uses(_method, depth, max, _access, expanded) when depth > max,
    do: {[], expanded, []}

  defp uses(method, depth, max, access, expanded) do
    {collected, calls} = collect(method, access)

    collected
    |> Enum.reduce({[], expanded}, fn use, {acc, expanded} ->
      contract = use.contract
      access = %{access | home: SdmapReach.application(access.home)}
      at = {access.home, contract.id}
      seen = MapSet.member?(expanded, at)
      data = stops?(use, contract, access)
      ends = ending(use, seen, data, access)

      step =
        step(depth, use.link, use.via, contract, access, %{
          seen: seen,
          ends: data,
          end: ends,
          condition: use.condition,
          after: use.after,
          then: use.then,
          while: use.while
        })

      if seen or ends != nil do
        {[step | acc], expanded}
      else
        expanded = MapSet.put(expanded, at)
        {below, expanded} = offerers(contract, depth + 1, max, access, expanded)
        {Enum.reverse(below, [step | acc]), expanded}
      end
    end)
    |> then(fn {acc, expanded} -> {Enum.reverse(acc), expanded, calls} end)
  end

  # A stored contract ends the chain, unless code writes it and a trigger
  # stands for data arriving there (`SdmapReach`).
  defp stops?(use, contract, access) do
    case SdmapSpec.Contract.concept(contract.type) do
      "configuration" -> true
      "data" -> use.link.type != "writes" or access.ends?.(contract)
      _ -> false
    end
  end

  # How the chain ends at a use: at stored data, or at a request or
  # message that no method of the map serves.
  defp ending(_use, _seen, true, _access), do: "data"
  defp ending(_use, true, _data, _access), do: nil

  defp ending(%{link: %Link{type: type}} = use, false, false, access)
       when type in ["requests", "publishes"],
       do: if(access.next.(use.contract, access.home) == [], do: "no_provider")

  defp ending(_use, _seen, _data, _access), do: nil

  defp step(depth, link, via, element, access, extra) do
    Map.merge(
      %{
        depth: depth,
        link: link,
        via: via,
        element: element,
        shown: access.owner.(element.id) || element,
        seen: false,
        ends: false,
        dispatch: false,
        condition: nil,
        after: [],
        then: nil,
        while: [],
        end: nil,
        calls: []
      },
      extra
    )
  end

  ## The uses of one method

  # The contract uses reached from `method`, in the order of its code, with
  # their conditions, the internal calls before them and the use they
  # follow.
  defp collect(method, access) do
    flow = method.attributes["control_flow"]
    parallel = Concurrent.read(flow)
    {items, internal} = top(method, parallel, access)

    uses =
      items
      |> Enum.reduce({[], [], []}, fn item, {done, prior, open} ->
        open = Enum.reject(open, &ended?(parallel, &1, item))
        use = use_of(item, internal, prior, beside(open, parallel, item), {flow, parallel})
        {[use | done], [item | prior], if(item.open, do: [item | open], else: open)}
      end)
      |> elem(0)
      |> Enum.reverse()

    calls = internal |> Enum.sort_by(& &1.pos) |> Enum.map(& &1.name) |> cut()
    {uses, calls}
  end

  defp use_of(item, internal, prior, beside, {flow, parallel}) do
    after_names =
      for call <- internal,
          before?(call.pos, item.pos),
          not call.open or ended?(parallel, call, item),
          do: call.name

    follows = follows(parallel, item)

    %{
      link: item.link,
      via: item.via,
      contract: item.contract,
      condition: item.condition,
      after: cut(after_names),
      then:
        Enum.find_value(
          prior,
          &if(follows?({flow, parallel, follows}, &1, item), do: &1.contract)
        ),
      while: beside |> Enum.map(& &1.contract) |> cut()
    }
  end

  # Of the uses that the method has not waited for yet, those that may run
  # when `item` does, in the order of the code.
  defp beside([], _parallel, _item), do: []

  defp beside(open, parallel, item) do
    follows = follows(parallel, item)

    open
    |> Enum.filter(&(beside?(&1, item, parallel) and &1.pos not in follows))
    |> Enum.reject(&(&1.contract == item.contract))
    |> Enum.reverse()
  end

  # Tasks that one node starts and waits for (`invokeAll`) run beside each
  # other.
  defp beside?(%{pos: pos} = a, %{pos: pos} = b, parallel),
    do: a.code != b.code and Concurrent.ends(parallel, pos) == pos

  defp beside?(a, b, _parallel), do: before?(a.pos, b.pos)

  # Whether the method has waited for what `call` started when `item` runs.
  defp ended?(parallel, call, item) do
    case Concurrent.ends(parallel, call.pos) do
      nil -> false
      at -> call.pos != item.pos and is_integer(item.pos) and item.pos >= at
    end
  end

  defp follows(parallel, %{pos: pos}) when is_integer(pos), do: Concurrent.follows(parallel, pos)
  defp follows(_parallel, _item), do: MapSet.new()

  # Whether `b` runs only after `a` is done.
  defp follows?({flow, parallel, follows}, %{pos: a} = first, %{pos: b})
       when is_integer(a) and is_integer(b) do
    (not first.open or a in follows or waited?(flow, Concurrent.ends(parallel, a), b)) and
      Flow.before?(flow, a, b)
  end

  defp follows?(_flow, _a, _b), do: false

  defp waited?(_flow, nil, _b), do: false
  defp waited?(flow, at, b), do: at == b or (at < b and Flow.before?(flow, at, b))

  # The uses reached from the top method, and its calls that reach none
  # (position, name and whether it may still run later), the internal steps.
  defp top(method, parallel, access) do
    {uses, internal, _visited} =
      method
      |> steps(access)
      |> Enum.reduce({[], [], MapSet.new([method.id])}, fn step, acc ->
        in_place(step, acc, &top_step(&1, &2, {method, parallel}, access))
      end)

    {Enum.reverse(uses), internal |> Enum.reverse() |> Enum.uniq()}
  end

  # The steps out of a method, each with the code that intercepts it
  # before or round it, and after it.
  defp steps(method, access), do: method |> access.next.(access.home) |> Aspects.by_place()

  # Runs `walk` for a step (its link, target, and the id of the place it
  # stands at with whether that runs beside its caller) and the code that intercepts it. What code round the step
  # does where it has gone on to it (`behind`) comes after the step.
  # `state` is a tuple with the uses so far first, the last one first.
  defp in_place({before, {place, target, _}, later}, state, walk) do
    {state, tails} =
      Enum.reduce(before, {state, []}, fn {link, code, _}, {state, tails} ->
        done = elem(state, 0)
        state = running(link, code, {place.to, false}, put_elem(state, 0, []), walk)
        {tail, first} = Enum.split_with(elem(state, 0), & &1.behind)
        tail = Enum.map(tail, &%{&1 | behind: false})
        {put_elem(state, 0, first ++ done), [tail | tails]}
      end)

    walk_running = fn {link, code, _}, state ->
      running(link, code, {place.to, false}, state, walk)
    end

    async? = Enum.any?(before, &Concurrent.async?(elem(&1, 1)))
    state = running(place, target, {place.to, async?}, state, walk)
    state = Enum.reduce(later, state, walk_running)
    Enum.reduce(tails, state, &put_elem(&2, 0, &1 ++ elem(&2, 0)))
  end

  # What a step does, if it runs; where only the run decides whether it
  # does, under a condition.
  defp running(link, code, place, state, walk) do
    case Aspects.runs(link) do
      :never ->
        state

      :always ->
        walk.({link, code, place}, state)

      :possible ->
        done = elem(state, 0)
        state = walk.({link, code, place}, put_elem(state, 0, []))
        may = Enum.map(elem(state, 0), &%{&1 | condition: combine(may(link), &1.condition)})
        put_elem(state, 0, may ++ done)
    end
  end

  # When a step runs that what intercepts it may keep from running, or
  # that intercepts another one only on a failure; `nil` if unknown.
  defp may(%Link{type: "intercepts", attributes: %{"phase" => "after_throwing"}}),
    do: ["if the call fails"]

  defp may(%Link{type: "intercepts"}), do: nil
  defp may(%Link{}), do: ["if the code round it goes on"]

  defp top_step({link, target, {place, async?}}, state, {method, parallel}, access) do
    {uses, internal, visited} = state
    flow = method.attributes["control_flow"]

    if contract?(target) do
      {[direct_use(method, flow, link, target, :always) | uses], internal, visited}
    else
      nodes = Flow.calls_to(flow, key_of(place, target, access))
      pos = first(nodes)
      visited = MapSet.put(visited, target.id)
      {below, visited} = walk(target, Flow.condition(flow, nodes), access, visited)
      open = async? or Concurrent.parallel?(parallel, pos)
      below = Enum.map(below, &%{&1 | pos: pos, open: &1.open or open, code: target.id})
      # A call of a gRPC stub makes the request it stands for.
      internal =
        if below == [] and SdmapReach.stub_address(method, target.key, target) == nil,
          do: [%{pos: pos, name: name(target, access), open: open} | internal],
          else: internal

      {Enum.reverse(below, uses), internal, visited}
    end
  end

  defp direct_use(method, flow, link, contract, prefix) do
    nodes =
      case link.attributes["lines"] do
        lines when is_list(lines) ->
          lines |> Enum.flat_map(&Flow.calls_at(flow, &1)) |> Enum.sort()

        _ ->
          []
      end

    %{
      link: link,
      via: method,
      contract: contract,
      condition: combine(prefix, use_condition(link, method, flow, nodes)),
      pos: first(nodes),
      behind: false,
      open: false,
      code: contract.id
    }
  end

  # A use found at calls has their condition. Reading, writing or requiring
  # a contract without lines belongs to the method as a whole (a
  # repository method and its table), so it happens when the method runs,
  # and so does any use of an abstract method (a declarative client such
  # as a Feign method); a request or message without lines may happen
  # anywhere in it.
  defp use_condition(link, method, flow, []) do
    if link.type in @whole_method or "abstract" in List.wrap(method.attributes["access"]),
      do: :always,
      else: Flow.condition(flow, [])
  end

  defp use_condition(_link, _method, flow, nodes), do: Flow.condition(flow, nodes)

  defp before?(a, b) when is_integer(a) and is_integer(b), do: a < b
  defp before?(_a, _b), do: false

  defp cut(names) do
    names = Enum.uniq(names)
    if length(names) > @max_after, do: Enum.take(names, @max_after) ++ ["…"], else: names
  end

  # The uses reached from `method` under `prefix`, in the order of the
  # code, each with the position of the call in the top method that leads
  # to it (`pos`), and whether that is behind the place where the code
  # goes on to what it intercepts (`behind`), and whether the method may
  # end before it does (`open`).
  defp walk(method, prefix, access, visited) do
    {uses, visited} =
      method
      |> steps(access)
      |> Enum.reduce({[], visited}, &in_place(&1, &2, walk_step(method, prefix, access)))

    proceeds = SdmapReach.Order.proceeds(method.attributes)

    uses =
      Enum.reduce(uses, [], &[%{&1 | behind: &1.behind or behind?(&1.pos, proceeds)} | &2])

    {uses, visited}
  end

  defp behind?(pos, proceeds), do: is_integer(pos) and proceeds != nil and pos > proceeds

  defp walk_step(method, prefix, access) do
    flow = method.attributes["control_flow"]
    parallel = Concurrent.read(flow)

    fn {link, target, {place, async?}}, {acc, visited} ->
      cond do
        contract?(target) ->
          {[direct_use(method, flow, link, target, prefix) | acc], visited}

        MapSet.member?(visited, target.id) or MapSet.size(visited) > @max_methods ->
          {acc, visited}

        true ->
          nodes = Flow.calls_to(flow, key_of(place, target, access))
          inner = combine(prefix, Flow.condition(flow, nodes))
          {below, visited} = walk(target, inner, access, MapSet.put(visited, target.id))
          pos = first(nodes)
          open = async? or Concurrent.parallel?(parallel, pos)
          waited = Concurrent.ends(parallel, pos) != nil
          below = Enum.map(below, &%{&1 | pos: pos, open: (&1.open or open) and not waited})
          {Enum.reverse(below, acc), visited}
      end
    end
  end

  # The key of the method a call node names: the called method, also when
  # the step is a method it may be dispatched to.
  defp key_of(id, target, access) do
    if id == target.id, do: target.key, else: (access.element.(id) || target).key
  end

  defp first([]), do: :none
  defp first([n | _]), do: n

  defp combine(nil, _), do: nil
  defp combine(_, nil), do: nil
  defp combine(:always, c), do: c
  defp combine(p, :always), do: p
  defp combine(p, c), do: p ++ c

  defp name(method, access) do
    label = access.label.(method)

    case access.owner.(method.id) do
      nil -> label
      %Element{id: id} when id == method.id -> label
      owner -> "#{owner.name}.#{label}"
    end
  end

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil
end
