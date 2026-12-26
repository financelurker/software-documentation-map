# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Impact do
  @moduledoc """
  What an element sets off and what sets it off, and the way from one
  element to another: the answers behind `SdmapCore.Query.impact/4` and
  `SdmapCore.Query.path/5`.

  **Effects** (`effects/2`), downstream from methods or contracts: every
  contract that the code reads, writes, requests or sends to, in the
  methods themselves or in the code they call, directly or by dispatch.
  From a request, a message or written data that code of the map
  receives, the search goes on to the methods that receive it
  (`receivers`), as a chain does (`SdmapReach`). Stored data
  that no trigger watches and configuration end it. Each effect comes
  once, with the methods that make it, without the decisions on the way:
  where the fewest requests, messages and written data lie between the
  start and it, and there at its first place in the code. Where the code
  right behind another request, message or written data makes it too, it
  is `repeated`.

  **Triggers** (`triggers/2`), upstream: the entries of the map (as
  `SdmapCore.Query.entries/5` chooses them) from which the elements can be
  reached, each with the methods that receive it on the way (those that
  offer it, or else those a `matches` link joins to it).

  Both are searches over the whole graph: each method and contract is
  visited once, so neither needs a depth. They stop after #{100_000}
  visits and say so (`cut`).

  A **path** (`path/4`) holds the way from one element to another with
  its decisions: the effects before the target, the decisions it depends
  on with the branch it needs (`must`) and the branches that leave
  (`exits`), and the target itself. Its tree is at most `depth` links
  deep; the methods expanded and the items of a tree are bounded too
  (#{100_000} and #{5_000}).

  Everything is sorted by the order of the code, then by link type, key
  and id, so the result does not depend on the order of the map.
  """

  alias SdmapCore.Query.{Aspects, Flow}
  alias SdmapSdk.{Element, Link}

  @max_expansions 100_000
  @max_size 5_000
  @max_visits 100_000
  # How a path starts (see `prune/3`).
  @from_here %{own: true, loop: false, possible: false, around: false}
  @receiving ["requests", "publishes", "writes"]

  @typedoc """
  What the trees need of the map. `outgoing` gives what a method does
  (`t:SdmapCore.Query.Aspects.out/0`), for a chain in an application
  (`SdmapReach.own/3`); it may leave out the steps to methods for whose ids
  the function says that they are known already. `receivers` gives the
  same for a contract: the methods that receive it. `home` gives the
  application a chain is in at an element (`SdmapReach.home/2`), `behind`
  the one it is in at the code a link leads to from a contract
  (`SdmapReach.behind/4`), and `others` the applications it is not in if
  a method uses a contract (`SdmapReach.others/2`).
  """
  @type access :: %{
          element: (String.t() -> Element.t() | nil),
          outgoing: (Element.t(), (String.t() -> boolean()), SdmapReach.home() ->
                       [{Link.t(), Element.t(), boolean()}]),
          receivers: (Element.t() -> [{Link.t(), Element.t(), boolean()}]),
          ends?: (Element.t() -> boolean()),
          callers: (Element.t() -> [String.t()]),
          users: (Element.t() -> [Element.t()]),
          offered: (Element.t() -> [Element.t()]),
          entry?: (Element.t() -> boolean()),
          home: (Element.t() | nil -> SdmapReach.home()),
          behind: (Link.t(), SdmapReach.home() -> SdmapReach.home()),
          others: (Element.t(), Element.t() -> [String.t()])
        }

  @typedoc """
  An item of the tree that `path/4` prunes. Every item has `kind` and
  `hit` (whether the target of a path is in it). By kind:

    * `:effect`: `link`, `via` (the method), `element` (the contract),
      `possible` (it may not run, or is reached by dispatch),
      `receivers` (items of kind `:handler`), `unknown` (`true` if the map
      cannot tell when it happens);
    * `:call`: `link`, `element` (the called method), `possible` (reached
      by dispatch, or it may not run), `items`, `unknown`; code that
      intercepts holds what it goes on to among its items (with `inside`,
      which runs as surely as the code round it does not say);
    * `:handler`: `link` (the realization link of the method that
      receives), `element` (the method), `possible` (reached through a
      `matches` link), `items`;
    * `:decision`: `method`, `node`, `condition`, `computed`, `line`,
      `branches` (each `guard`, `items`, `ends`);
    * `:loop`: as a decision, with `body` (the items that repeat) and
      `stay` (the guards that stay in the loop) instead of branches;
    * `:catch`: `exception`, `items`;
    * `:cut`: `reason` (`:depth`, `:size` or `:expansions`).
  """
  @type item :: map()

  @typedoc """
  An effect: the first `link` of its kind to `element` (the contract),
  the methods that make it (`via`, in the order found), the contract it
  lies behind (`through`: the last request, message or data it was
  reached across, or nil), whether it may happen only by dispatch, in
  code or behind code that intercepts a place and may not run or not go on
  (`SdmapCore.Query.Aspects.runs/1`), or through a `matches` link
  (`possible`) and, for a request or a message,
  whether a method of the map receives it (`received`; `true` for other
  links). `later` says that an effect behind `through` does not happen
  while its sender waits, as the `listens` link of the method that
  received it tells: the `phase` of the sender's transaction after which the listener
  runs (such as `after_commit`), or else `asynchronous` for a listener
  that does not run in the sender's thread (no `synchronous: true`); nil
  otherwise, and so for an effect that a method running while the sender
  waits makes too.
  """
  @type effect :: %{
          link: Link.t(),
          element: Element.t(),
          via: [Element.t()],
          through: Element.t() | nil,
          possible: boolean(),
          received: boolean(),
          later: String.t() | nil
        }

  @typedoc """
  An effect that the code right behind the contract `through` makes too,
  while the list of effects holds it elsewhere: `link`, `element`, `via`
  and `possible` as for an effect, for this place; `before`: how many of
  the effects come before it in the order of the code.
  """
  @type repeated :: %{
          link: Link.t(),
          element: Element.t(),
          via: [Element.t()],
          through: Element.t(),
          possible: boolean(),
          before: non_neg_integer()
        }

  @typedoc """
  A trigger: an entry of the map (`entry`) and the methods that receive
  it on the way to the target (`via`), `self: true` if it is a target
  itself, and `called`: whether code of the map requests, sends or writes
  to it.
  """
  @type trigger :: %{
          entry: Element.t(),
          via: [Element.t()],
          self: boolean(),
          called: boolean()
        }

  @doc """
  The effects of `starts` (methods and contracts, with the code that
  intercepts them), one for each link type
  and contract, in the order the code makes them: depth first, by the
  order of the steps of each method (`access.outgoing`), and what code
  intercepts where that code goes on to it. An effect that
  is made at several places stands where the fewest contracts lie
  between (`through`), and there at the first one; `repeated` holds it
  for each other contract right behind which the code makes it too. `cut`
  is `true` if the search stopped at its bound.
  """
  @spec effects([Aspects.tree()], access()) ::
          %{effects: [effect()], repeated: [repeated()], cut: boolean()}
  def effects(starts, access) do
    all = search(starts, access, true, nil)
    # The search without dispatch only tells which of these effects are
    # sure; it ends once it has found them all.
    sure = search(starts, access, false, map_size(all.effects) + map_size(all.made))

    effects =
      all.effects
      |> Enum.sort_by(fn {_key, e} -> e.place end)
      |> Enum.map(fn {key, e} ->
        e = %{e | via: Enum.reverse(e.via), possible: not Map.has_key?(sure.effects, key)}
        Map.drop(e, [:depth, :place, :again, :home])
      end)

    repeated =
      for {{_behind, key} = at, m} <- Enum.sort_by(all.made, fn {_at, m} -> m.place end),
          %{through: through} <- [all.effects[key]],
          m.through.id != (through && through.id) do
        before = Enum.count(all.effects, fn {_key, e} -> e.place < m.place end)
        m = %{m | via: Enum.reverse(m.via)} |> Map.take([:link, :element, :via, :through])
        Map.merge(m, %{possible: not Map.has_key?(sure.made, at), before: before})
      end

    %{effects: effects, repeated: repeated, cut: all.cut}
  end

  @doc """
  The entries from which any of `targets` (methods and contracts) can be
  reached, sorted by type, key and id; entries that are targets
  themselves come first. `cut` is `true` if the search stopped at its
  bound.
  """
  @spec triggers([Element.t()], access()) :: %{triggers: [trigger()], cut: boolean()}
  def triggers(targets, access) do
    {found, cut} = backward(targets, access)
    ids = MapSet.new(found, & &1.id)
    own = MapSet.new(targets, & &1.id)

    others =
      for entry <- found,
          contract?(entry) and access.entry?.(entry),
          not MapSet.member?(own, entry.id),
          serves?(entry, own, access) do
        %{
          entry: entry,
          via: receiving(entry, ids, access),
          self: false,
          called: access.users.(entry) != []
        }
      end
      |> Enum.sort_by(&{&1.entry.type, &1.entry.key, &1.entry.id})

    self =
      for t <- Enum.sort_by(targets, &{&1.type, &1.key, &1.id}),
          contract?(t) and access.entry?.(t),
          do: %{entry: t, via: [], self: true, called: access.users.(t) != []}

    %{triggers: self ++ others, cut: cut}
  end

  # Whether an entry reaches one of the targets (by id). The search
  # backwards does not know the calls that serve an entry (attribute
  # `calls` of its links); where a link names some, one forwards tells.
  defp serves?(entry, targets, access) do
    if Enum.any?(received(entry, access), fn {l, _, _} -> is_map(l.attributes["calls"]) end) do
      all = search([{nil, entry, false, []}], access, true, nil)
      ids = Enum.map(all.seen, fn {{_home, id}, _} -> id end)
      ids = ids ++ Enum.map(all.effects, fn {{_type, id}, _} -> id end)
      all.cut or Enum.any?(ids, &MapSet.member?(targets, &1))
    else
      true
    end
  end

  # The methods on the way that receive an entry: those that offer it
  # themselves, or else those a `matches` link joins to it.
  defp receiving(entry, ids, access) do
    {sure, possible} =
      for {link, method, possible} <- received(entry, access),
          link.type != "intercepts",
          MapSet.member?(ids, method.id) do
        {method, possible}
      end
      |> Enum.split_with(&(not elem(&1, 1)))

    Enum.map(if(sure == [], do: possible, else: sure), &elem(&1, 0))
  end

  # The methods that receive a contract, with the code that intercepts them.
  defp received(contract, access),
    do: for({_link, steps} <- access.receivers.(contract), step <- flat(steps), do: step)

  defp flat(steps),
    do: Enum.flat_map(steps, fn {link, method, p, inner} -> [{link, method, p} | flat(inner)] end)

  ## Effects

  # A depth-first search from the starts; `possible`: whether to follow
  # calls by dispatch and receivers through `matches` links. It ends
  # early once it has found `wanted` effects (nil: never). Each element
  # is on the stack with what runs where it goes on to what it intercepts
  # (`inner`, a stack too) and its level: the contract it lies behind
  # (`through`), how many lie between the start and it (`depth`), `later`
  # (see `t:effect/0`) and the application the search is in there (`home`,
  # rule 9): an element is visited for each. An element or effect found
  # again with fewer contracts between is visited or placed again. `made` holds each
  # effect for every contract it is made right behind: there the search
  # looks once more (`again`, `extra` visits) at what it has visited
  # behind another contract (`behind`: the elements by contract).
  defp search(starts, access, possible, wanted) do
    level = %{through: nil, depth: 0, later: nil, again: false, home: nil}
    stack = stacked(starts, [], true, fn _link, e -> %{level | home: access.home.(e)} end)
    state = %{seen: %{}, effects: %{}, visits: 0, cut: false, wanted: wanted}
    state = Map.merge(state, %{made: %{}, behind: %{}, extra: 0})

    walk(stack, access, possible, state)
  end

  defp walk([], _access, _possible, state), do: state

  defp walk(_stack, _access, _possible, %{wanted: wanted, effects: effects, made: made} = state)
       when map_size(effects) + map_size(made) == wanted,
       do: state

  defp walk(_stack, _access, _possible, %{visits: v} = state) when v >= @max_visits,
    do: %{state | cut: true}

  defp walk([{:effect, link, to, by, %{again: true} = level} | rest], access, possible, state) do
    state = made(state, link, to, by, level)
    walk(rest, access, possible, %{state | extra: state.extra + 1})
  end

  defp walk([{:effect, link, contract, method, level} | rest], access, possible, state) do
    key = {link.type, contract.id}
    state = if level.through, do: made(state, link, contract, method, level), else: state

    e =
      case state.effects do
        %{^key => e} ->
          %{e | via: if(method in e.via, do: e.via, else: [method | e.via])}

        _ ->
          %{
            link: link,
            element: contract,
            via: [method],
            through: nil,
            possible: false,
            received: received?(link, contract, access),
            later: nil,
            depth: nil,
            place: nil
          }
      end

    # A number sorts before nil: a new effect is placed, a known one only
    # where fewer contracts lie between.
    e =
      if level.depth < e.depth,
        do: Map.merge(e, Map.put(level, :place, state.visits + state.extra)),
        else: e

    state = %{state | effects: Map.put(state.effects, key, e), visits: state.visits + 1}
    behind = %{level | through: contract, depth: level.depth + 1, later: nil, again: false}
    behind = %{behind | home: SdmapReach.application(level.home)}
    next = if link.type in @receiving, do: [{:node, contract, [], behind}], else: []
    walk(next ++ rest, access, possible, state)
  end

  # Behind a contract, the search also looks once more at what it has
  # visited behind another one with as few contracts between (`again`),
  # for what is made here too; these visits have a bound of their own.
  defp walk(
         [{:node, element, inner, %{through: %Element{}} = level} | rest],
         access,
         possible,
         state
       ) do
    again = level.again or seen?(state.seen, {level.home, element.id}, level.depth)

    cond do
      again and behind?(state, element.id, level) ->
        walk(inner ++ rest, access, possible, state)

      again and state.extra >= @max_visits ->
        walk(inner ++ rest, access, possible, %{state | cut: true})

      true ->
        level = %{level | again: again}
        state = visit(state, element.id, level)
        steps = steps(element, inner, level, access, possible, &known?(state, &1, level))
        walk(steps ++ rest, access, possible, state)
    end
  end

  defp walk([{:node, %Element{id: id} = element, inner, level} | rest], access, possible, state) do
    at = {level.home, id}

    case state.seen do
      %{^at => depth} when depth <= level.depth ->
        walk(inner ++ rest, access, possible, state)

      seen ->
        state = %{state | seen: Map.put(seen, at, level.depth), visits: state.visits + 1}
        # Visited with as few contracts between: the search passes them.
        # (A number sorts before nil.)
        known? = &(state.seen[{level.home, &1}] <= level.depth)
        steps = steps(element, inner, level, access, possible, known?)
        walk(steps ++ rest, access, possible, state)
    end
  end

  # Whether the search has been at an element behind the contract of the
  # level, and whether it passes it there.
  defp behind?(state, id, level),
    do: seen?(state.behind, {level.through.id, level.home, id}, level.depth)

  defp known?(state, id, level) do
    behind?(state, id, level) and
      (level.again or seen?(state.seen, {level.home, id}, level.depth))
  end

  defp seen?(seen, id, depth), do: match?(%{^id => at} when at <= depth, seen)

  defp visit(state, id, level) do
    at = {level.through.id, level.home, id}
    state = %{state | behind: Map.put(state.behind, at, level.depth)}
    seen = Map.put(state.seen, {level.home, id}, level.depth)

    if level.again,
      do: %{state | extra: state.extra + 1},
      else: %{state | seen: seen, visits: state.visits + 1}
  end

  # What the code right behind a contract makes, by contract and effect:
  # the methods and the place, as for an effect.
  defp made(state, link, contract, method, level) do
    at = {level.through.id, {link.type, contract.id}}
    m = Map.get(state.made, at, %{link: link, element: contract, via: [], depth: nil})
    m = %{m | via: if(method in m.via, do: m.via, else: [method | m.via])}
    placed = Map.merge(m, Map.put(level, :place, state.visits + state.extra))
    %{state | made: Map.put(state.made, at, if(level.depth < m.depth, do: placed, else: m))}
  end

  # Whether a method of the map receives a request or a message.
  defp received?(%Link{type: type}, contract, access) when type in ["requests", "publishes"],
    do: Enum.any?(received(contract, access), fn {l, _m, _p} -> l.type != "intercepts" end)

  defp received?(_link, _contract, _access), do: true

  defp steps(element, inner, level, access, possible, known?) do
    cond do
      not contract?(element) ->
        element
        |> access.outgoing.(known?, level.home)
        |> Enum.flat_map(&along(&1, inner, possible, {element, level}))

      access.ends?.(element) ->
        []

      true ->
        for {_link, steps} <- access.receivers.(element),
            step <- stacked(steps, [], possible, &received_at(&1, &2, level, access)),
            do: step
    end
  end

  defp along(:proceed, inner, _possible, _at), do: inner

  defp along({_link, steps}, inner, possible, at),
    do: stacked(steps, inner, possible, fn _link, _target -> at end)

  defp received_at(link, _method, level, access) do
    level = %{level | later: level.through && later(link)}
    %{level | home: access.behind.(link, level.home)}
  end

  # Steps as the search has them on its stack; without what is only
  # `possible` if it does not follow that, but with what is inside.
  # `inner`: what stands for `:proceed`; `at` gives the level of a step, for
  # one that may lead to a contract with the method that makes it.
  defp stacked(steps, inner, possible, at) do
    Enum.flat_map(steps, fn {link, target, p, inside} ->
      inside = if inside == :proceed, do: inner, else: stacked(inside, [], possible, at)

      if p and not possible,
        do: inside,
        else: [stack_item(link, target, inside, at.(link, target))]
    end)
  end

  defp stack_item(link, target, inside, {method, level}) do
    if contract?(target),
      do: {:effect, link, target, method, level},
      else: {:node, target, inside, level}
  end

  defp stack_item(_link, target, inside, level), do: {:node, target, inside, level}

  @doc """
  When the listener of a `listens` link runs, if not while the sender
  waits (see `t:effect/0`); nil for any other link.
  """
  @spec later(Link.t()) :: String.t() | nil
  def later(%Link{type: "listens", attributes: %{"phase" => phase}}) when is_binary(phase),
    do: phase

  def later(%Link{type: "listens", attributes: %{"synchronous" => true}}), do: nil
  def later(%Link{type: "listens"}), do: "asynchronous"
  def later(_link), do: nil

  @doc """
  The paths from `from` (a method or a contract) to `to` (a method or a
  contract), at most `depth` links long: `[%{handler: item | nil, items:
  path}]`, one for each receiver of a contract `from`, one for a method.
  A path from an element to itself is just its target.
  """
  @spec path(Element.t(), Element.t() | [Element.t()], access(), pos_integer()) :: [map()]
  def path(from, %Element{} = to, access, depth), do: path(from, [to], access, depth)

  def path(from, tos, access, depth) do
    if Enum.any?(tos, &(&1.id == from.id)),
      do: [%{handler: nil, items: [%{kind: :target, element: from, item: nil}]}],
      else: from |> paths(access, depth, ctx(Enum.map(tos, & &1.id))) |> elem(0)
  end

  ## Building the tree

  defp ctx(targets),
    do: %{targets: MapSet.new(targets), memo: %{}, analyses: %{}, expansions: 0, size: 0}

  defp roots(start, access, depth, ctx) do
    home = access.home.(start)

    if contract?(start),
      do: handlers(start, home, access, depth, [start.id], ctx),
      else: method_items(start, [], home, access, depth, [start.id], ctx)
  end

  defp paths(start, access, depth, ctx) do
    {items, ctx} = roots(start, access, depth, ctx)

    paths =
      if contract?(start) do
        for %{hit: true} = h <- items do
          %{handler: strip(h, @from_here), items: through_handler(h, within(@from_here, h), ctx)}
        end
      else
        case prune(items, @from_here, ctx) do
          nil -> []
          path -> [%{handler: nil, items: path}]
        end
      end

    {paths, ctx}
  end

  defp through_handler(h, opts, ctx) do
    if target?(h.element, ctx) and not any_hit?(h.items),
      do: [%{kind: :target, element: h.element, item: nil}],
      else: prune(h.items, opts, ctx) || []
  end

  # The receivers of a contract, each with its tree and that of the code
  # that intercepts it; `home`: the
  # application the path is in (rule 9), as in the search for effects.
  defp handlers(contract, home, access, left, stack, ctx) do
    if access.ends?.(contract) do
      {[], ctx}
    else
      contract
      |> access.receivers.()
      |> Enum.map_reduce(ctx, fn {_link, steps}, ctx ->
        here = %{method: nil, flow: nil, access: access, home: home, left: left, stack: stack}
        handler(steps, here, ctx)
      end)
    end
  end

  defp handler([{link, method, possible, []}], here, ctx) do
    {items, ctx} = items_of(method, link, [], here, ctx)
    {handler_item(link, method, possible, items, target?(method, ctx)), grow(ctx, 1)}
  end

  # Received through code that intercepts it: the method is a call in
  # there. Where only code before or after it leads to the target, that is
  # what receives the contract on the way.
  defp handler(steps, here, ctx) do
    {items, ctx} = step_items(steps, [], here, ctx)

    apart =
      with %{link: %{type: "intercepts"}} = item <- Enum.find(items, & &1.hit),
           false <- Aspects.goes_on?(item.element),
           do: {item.link, item.element, item.possible},
           else: (_ -> nil)

    steps = flat(steps)

    {link, method, possible} =
      apart || Enum.find(steps, hd(steps), fn {l, _, _} -> l.type != "intercepts" end)

    {handler_item(link, method, possible, items, false), grow(ctx, 1)}
  end

  defp handler_item(link, method, possible, items, hit) do
    hit = hit or any_hit?(items)
    %{kind: :handler, link: link, element: method, possible: possible, items: items, hit: hit}
  end

  # The items of a method, with `inner`, those of what it intercepts, where
  # it goes on to that.
  defp method_items(method, inner, home, access, left, _stack, ctx) when left <= 0 do
    if access.outgoing.(method, &none/1, home) in [[], [:proceed]],
      do: {inner, ctx},
      else: {[cut(:depth) | inner], grow(ctx, 1)}
  end

  # The items of a method alone are found once for each place in the tree.
  defp method_items(method, [], home, access, left, stack, ctx) do
    key = {method.id, left, home}

    case ctx.memo do
      %{^key => {_items, size}} when ctx.size + size > @max_size ->
        {[cut(:size)], grow(ctx, 1)}

      %{^key => {items, size}} ->
        {items, grow(ctx, size)}

      _ ->
        before = ctx.size
        {items, ctx} = bounded(method, [], home, access, left, stack, ctx)
        {items, %{ctx | memo: Map.put(ctx.memo, key, {items, ctx.size - before})}}
    end
  end

  defp method_items(method, inner, home, access, left, stack, ctx),
    do: bounded(method, inner, home, access, left, stack, ctx)

  defp bounded(_method, inner, _home, _access, _left, _stack, %{size: size} = ctx)
       when size > @max_size,
       do: {[cut(:size) | inner], ctx}

  defp bounded(_method, inner, _home, _access, _left, _stack, %{expansions: n} = ctx)
       when n >= @max_expansions,
       do: {[cut(:expansions) | inner], ctx}

  defp bounded(method, inner, home, access, left, stack, ctx),
    do: build(method, inner, home, access, left, stack, %{ctx | expansions: ctx.expansions + 1})

  defp cut(reason), do: %{kind: :cut, reason: reason, hit: false}

  defp grow(ctx, n), do: %{ctx | size: ctx.size + n}

  # The items of one method: its effects and calls, placed under the
  # decisions they depend on.
  defp build(method, inner, home, access, left, stack, ctx) do
    flow = method.attributes["control_flow"]
    {analysis, ctx} = analysis(method, flow, ctx)

    here = %{
      method: method,
      flow: flow,
      analysis: analysis,
      access: access,
      home: home,
      left: left,
      stack: stack
    }

    {events, ctx} =
      method
      |> access.outgoing.(&none/1, home)
      |> Enum.with_index()
      |> Enum.flat_map_reduce(ctx, fn {step, rank}, ctx ->
        events(here, step, inner, rank, ctx)
      end)

    {known, unknown} = Enum.split_with(events, &(&1.dependence != nil))

    unknown_items =
      unknown |> Enum.sort_by(& &1.rank) |> Enum.map(&Map.put(&1.item, :unknown, true))

    {arrange(known, method, analysis) ++ unknown_items, ctx}
  end

  defp analysis(method, flow, ctx) do
    case Map.fetch(ctx.analyses, method.id) do
      {:ok, a} ->
        {a, ctx}

      :error ->
        a = Flow.analyze(flow)
        {a, %{ctx | analyses: Map.put(ctx.analyses, method.id, a)}}
    end
  end

  # A tree shows every step, however often it leads to a method.
  defp none(_id), do: false

  # What a method does along one link, or where it goes on to what it
  # intercepts, with where that happens in the method (`dependence`, `pos`)
  # and its order among the others (`rank`).
  defp events(here, :proceed, inner, rank, ctx) do
    nodes = List.wrap(SdmapReach.Order.proceeds(here.method.attributes))
    {placed(inner, nodes, false, rank, here), ctx}
  end

  defp events(here, {link, steps}, inner, rank, ctx) do
    {nodes, whole?} =
      if link.type == "calls" do
        declared = here.access.element.(link.to)
        {if(declared, do: Flow.calls_to(here.flow, declared.key), else: []), false}
      else
        use_nodes(link, here)
      end

    {items, ctx} = step_items(steps, inner, here, ctx)
    {placed(items, nodes, whole?, rank, here), ctx}
  end

  defp placed(items, nodes, whole?, rank, here) do
    dependence = if whole?, do: [], else: Flow.dependence(here.analysis, nodes)
    pos = if whole?, do: -1, else: first(nodes)

    for {item, i} <- Enum.with_index(items),
        do: %{dependence: dependence, pos: pos, rank: {rank, i}, item: item}
  end

  # The items of steps at one place; `inner`: those for `:proceed`.
  defp step_items(steps, inner, here, ctx) do
    Enum.flat_map_reduce(steps, ctx, fn {link, target, possible, inside}, ctx ->
      {inside, ctx} =
        if inside == :proceed, do: {inner, ctx}, else: step_items(inside, [], here, ctx)

      if contract?(target),
        do: effect(link, here, target, possible, ctx),
        else: call(here, link, target, possible, inside, ctx)
    end)
  end

  defp call(here, link, target, possible, inside, ctx) do
    hit_self = target?(target, ctx)
    # What the code intercepts runs as surely as outside of it.
    inside = Enum.map(inside, &Map.put(&1, :inside, true))
    {items, ctx} = items_of(target, link, inside, here, ctx)

    if items == [] and not hit_self do
      {[], ctx}
    else
      item = %{
        kind: :call,
        link: link,
        element: target,
        possible: possible,
        items: items,
        unknown: false,
        hit: hit_self or any_hit?(items)
      }

      {[item], grow(ctx, 1)}
    end
  end

  defp items_of(%{id: id} = target, link, inner, here, ctx) do
    # Behind a contract, a link says in which application its receiver is.
    home = if here.method, do: here.home, else: here.access.behind.(link, here.home)

    if id in here.stack,
      do: {inner, ctx},
      else: method_items(target, inner, home, here.access, here.left - 1, [id | here.stack], ctx)
  end

  defp effect(link, here, contract, possible, ctx) do
    stack = [contract.id | here.stack]

    {receivers, ctx} =
      if link.type in @receiving and here.left > 1 and contract.id not in here.stack,
        do: handlers(contract, here.home, here.access, here.left - 1, stack, ctx),
        else: {[], ctx}

    item = %{
      kind: :effect,
      link: link,
      via: here.method,
      element: contract,
      possible: possible,
      receivers: receivers,
      unknown: false,
      hit: target?(contract, ctx) or Enum.any?(receivers, & &1.hit)
    }

    {[item], grow(ctx, 1)}
  end

  # The nodes of a use: its calls by line. Reading or writing without
  # lines belongs to the method as a whole (a repository method and its
  # table), so it happens when the method runs. Where the method goes on to
  # what it intercepts, it uses nothing itself.
  defp use_nodes(link, here) do
    nodes =
      case link.attributes["lines"] do
        lines when is_list(lines) ->
          at = SdmapReach.Order.proceeds(here.method.attributes)
          nodes = lines |> Enum.flat_map(&Flow.calls_at(here.flow, &1)) |> Enum.sort()
          if nodes == [at], do: nodes, else: nodes -- [at]

        _ ->
          []
      end

    {nodes, nodes == [] and link.type in ["reads", "writes"]}
  end

  defp first([]), do: nil
  defp first([n | _]), do: n

  ## Arranging events under decisions

  defp pos(nil), do: 1_000_000
  defp pos(n), do: n

  defp tail(events), do: Enum.map(events, &%{&1 | dependence: tl(&1.dependence)})

  # Decision entries are resolved here, since the events of one decision
  # come in groups by guard.
  defp resolve_entries(entries, events, method, analysis) do
    Enum.flat_map(entries, fn
      {key, {:decision, d, _, _}} -> [{key, decision_items(d, events, method, analysis)}]
      other -> [other]
    end)
  end

  defp decision_items(d, events, method, analysis) do
    info = Flow.decision(analysis, d)
    mine = Enum.filter(events, &match?([{^d, _} | _], &1.dependence))

    branches =
      for guard <- info.guards do
        items =
          mine
          |> Enum.filter(&match?([{_, ^guard} | _], &1.dependence))
          |> tail()
          |> arrange(method, analysis)

        %{guard: guard, items: items, ends: info.ends[guard]}
      end

    fields = %{
      method: method,
      node: d,
      condition: info.condition,
      computed: info.computed,
      line: info.line
    }

    cond do
      Enum.all?(branches, &(&1.items == [])) ->
        []

      info.loop != nil ->
        body = for b <- branches, b.guard in info.loop, item <- b.items, do: item
        exits = for b <- branches, b.guard not in info.loop, item <- b.items, do: item
        loop = Map.merge(fields, %{kind: :loop, stay: info.loop, body: body, hit: any_hit?(body)})
        if body == [], do: exits, else: [loop | exits]

      true ->
        [
          Map.merge(fields, %{
            kind: :decision,
            branches: branches,
            hit: Enum.any?(branches, &any_hit?(&1.items))
          })
        ]
    end
  end

  defp arrange(events, method, analysis) do
    {plain, nested} = Enum.split_with(events, &(&1.dependence == []))

    heads =
      nested
      |> Enum.map(&hd(&1.dependence))
      |> Enum.uniq_by(fn
        {:catch, e} -> {:catch, e}
        {d, _} -> d
      end)

    entries =
      Enum.map(plain, &{{pos(&1.pos), 0, &1.rank}, &1.item}) ++
        Enum.map(heads, fn
          {:catch, exception} ->
            items =
              nested
              |> Enum.filter(&match?([{:catch, ^exception} | _], &1.dependence))
              |> tail()
              |> arrange(method, analysis)

            {{2_000_000, 0, exception},
             %{kind: :catch, exception: exception, items: items, hit: any_hit?(items)}}

          {d, _} ->
            {{d, 1, 0}, {:decision, d, method, analysis}}
        end)

    entries
    |> resolve_entries(nested, method, analysis)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.flat_map(&List.wrap(elem(&1, 1)))
  end

  defp any_hit?(items), do: Enum.any?(items, & &1.hit)

  ## Paths

  # The path through `items` to the first item that holds the target, or
  # nil. `own`: the items are of the method the path goes on in, so an
  # early return blocks it; `loop`: inside a loop; `possible`: in code that
  # only may run, `around`: that was so for the code round the call they
  # are in, and is for what it intercepts (`inside`).
  defp prune(items, opts, ctx) do
    case Enum.split_while(items, &(not &1.hit)) do
      {_, []} -> nil
      {before, [hit | _]} -> way(before, opts) ++ through(hit, opts, ctx)
    end
  end

  # Items on the way: effects and calls as they are (without what they
  # set off elsewhere), decisions with a branch that leaves the way as
  # `must`.
  defp way(items, opts) do
    Enum.flat_map(items, fn
      %{kind: :effect} = e ->
        [strip(e, opts)]

      %{kind: :call} = c ->
        way(c.items, %{within(opts, c) | own: false})

      %{kind: :decision} = d ->
        blocking =
          for b <- d.branches,
              b.ends == :throw or (b.ends == :return and opts.own),
              do: b

        open = d.branches -- blocking

        if blocking != [] and open != [] do
          [
            must(d, Enum.map(open, & &1.guard), blocking, [], opts)
            | way(Enum.flat_map(open, & &1.items), opts)
          ]
        else
          [Map.merge(d, %{optional: true, possible: opts.possible})]
        end

      %{kind: :loop} = l ->
        [%{l | body: way(l.body, %{opts | loop: true})}]

      %{kind: :catch} = c ->
        [%{c | items: way(c.items, opts)}]

      other ->
        [other]
    end)
  end

  defp through(%{kind: kind} = item, opts, ctx) when kind in [:effect, :call] do
    cond do
      target?(item.element, ctx) ->
        [%{kind: :target, element: item.element, item: strip(item, opts)}]

      kind == :call ->
        prune(item.items, %{within(opts, item) | own: true}, ctx) || []

      true ->
        paths =
          for %{hit: true} = h <- item.receivers do
            opts = %{within(opts, h) | own: true}
            %{handler: strip(h, opts), items: through_handler(h, opts, ctx)}
          end

        [%{kind: :crossing, effect: strip(item, opts), paths: paths}]
    end
  end

  defp through(%{kind: :decision} = d, opts, ctx) do
    {hits, exits} = Enum.split_with(d.branches, &any_hit?(&1.items))
    paths = for b <- hits, do: %{guard: b.guard, items: prune(b.items, opts, ctx) || []}
    [must(d, Enum.map(hits, & &1.guard), exits, paths, opts)]
  end

  defp through(%{kind: :loop} = l, opts, ctx),
    do: [Map.merge(l, %{body: prune(l.body, %{opts | loop: true}, ctx) || [], inside: true})]

  defp through(%{kind: :catch} = c, opts, ctx),
    do: [%{c | items: prune(c.items, opts, ctx) || []}]

  defp must(d, guards, exits, paths, opts) do
    d
    |> Map.drop([:branches])
    |> Map.merge(%{kind: :must, guards: guards, exits: exits, paths: paths, every: opts.loop})
  end

  defp within(opts, item) do
    around = if Map.get(item, :inside, false), do: opts.around, else: opts.possible
    %{opts | possible: around or item.possible, around: around}
  end

  defp strip(%{kind: :effect} = e, opts),
    do: %{e | receivers: [], possible: e.possible or opts.possible}

  defp strip(%{kind: kind} = c, _opts) when kind in [:call, :handler], do: %{c | items: []}

  ## Triggers

  # What the targets can be reached from: a search backwards over calls
  # (also by dispatch), the contracts the methods offer and the code that
  # uses those, without a depth. The targets themselves are left in. Each
  # element goes with the applications that a chain through it to the
  # targets is not in (rule 9): the search leaves out the code of those
  # applications and what a method receives there.
  defp backward(targets, access) do
    frontier = Enum.map(targets, &{&1, []})
    {found, cut} = walk_back(frontier, access, MapSet.new(frontier, &at/1), frontier, 0)
    {found |> Enum.map(&elem(&1, 0)) |> Enum.uniq_by(& &1.id), cut}
  end

  defp at({element, not_in}), do: {element.id, not_in}

  defp walk_back([], _access, _seen, acc, _visits), do: {acc, false}

  defp walk_back(_frontier, _access, _seen, acc, visits) when visits > @max_visits,
    do: {acc, true}

  defp walk_back(frontier, access, seen, acc, visits) do
    next =
      frontier
      |> Enum.flat_map(fn {x, not_in} ->
        if contract?(x),
          do: users(x, not_in, access),
          else: unseen_callers(x, not_in, access, seen) ++ offered(x, not_in, access)
      end)
      |> Enum.reject(fn {x, not_in} -> access.home.(x) in not_in end)
      |> Enum.uniq_by(&at/1)
      |> Enum.sort_by(fn {x, not_in} -> {x.key, x.id, not_in} end)
      |> Enum.reject(&MapSet.member?(seen, at(&1)))

    seen = Enum.into(Enum.map(next, &at/1), seen)
    walk_back(next, access, seen, acc ++ next, visits + length(next))
  end

  # The callers (ids, see `t:access/0`) not seen yet: only these are read.
  defp unseen_callers(method, not_in, access, seen) do
    for id <- access.callers.(method),
        not MapSet.member?(seen, {id, not_in}),
        caller = access.element.(id),
        caller != nil,
        do: {caller, not_in}
  end

  # The code that uses a contract, each with the applications a chain is
  # not in if it does (rule 9).
  defp users(contract, not_in, access),
    do: for(m <- access.users.(contract), do: {m, also(not_in, access.others.(m, contract))})

  # The contracts a method offers, without those of the applications the
  # chain is not in; before a contract, it may be in any application.
  defp offered(method, not_in, access),
    do: for(c <- access.offered.(method), access.home.(c) not in not_in, do: {c, []})

  defp also(not_in, []), do: not_in
  defp also(not_in, more), do: Enum.sort(Enum.uniq(not_in ++ more))

  defp target?(%Element{id: id}, ctx), do: MapSet.member?(ctx.targets, id)

  defp contract?(element), do: SdmapSpec.Contract.concept(element.type) != nil
end
