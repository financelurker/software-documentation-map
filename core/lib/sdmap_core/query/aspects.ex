# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Aspects do
  @moduledoc """
  Cross-cutting behaviour on the way of a chain, as rule 7 of the
  specification's "Following a chain" says: where a chain reaches a method
  or leaves code through a contract, the code that intercepts that place
  runs there, from the outside in, `before` and `around` code before the
  place and the other code after it, and is followed like any other code.

  What intercepts a place comes from `SdmapSdk.Aspect.Index.resolve/2`, read
  through an `t:SdmapSdk.Aspect.Index.access/0`, so that every reader
  (`SdmapCore.Query.Index`, `SdmapCore.Query.Scan`) applies the same rules:
  links to the place or to an element it is within, their `scope`, and
  that a call within one class does not pass a proxy
  (`SdmapSdk.Aspect.Index.passes?/3`).
  """

  alias SdmapCore.Query.Flow
  alias SdmapSdk.Aspect.Index, as: Resolver
  alias SdmapSdk.{Element, Link}

  @typedoc "A step of a chain: the link followed, the element reached, whether by dispatch."
  @type step :: {Link.t(), Element.t(), boolean()}

  @typedoc """
  A step with what runs where the code it leads to goes on to what it
  intercepts: `inner`, or `:proceed` where a method that code calls does
  so for it (see `out/3`).
  """
  @type tree :: {Link.t(), Element.t(), boolean(), [tree()] | :proceed}

  @typedoc """
  What a method does (see `out/3`): for each of its links the steps, and
  `:proceed` where it goes on to what it intercepts.
  """
  @type out :: [{Link.t(), [tree()]} | :proceed]

  @typedoc """
  How the index is read (`t:SdmapSdk.Aspect.Index.access/0`), with an
  optional `resolve` that stands for `SdmapSdk.Aspect.Index.resolve/2`,
  such as one that keeps what it resolved, and `object`, which gives the
  object that a method calls another on (`SdmapReach.Passing.find/2`).
  """
  @type access :: %{
          required(:element) => (String.t() -> Element.t() | nil),
          required(:intercepts_to) => (String.t() -> [Link.t()]),
          required(:represented_by) => (String.t() -> [String.t()]),
          optional(:mapped_by) => (String.t() -> [String.t()]),
          optional(:resolve) => (String.t() -> [Link.t()]),
          optional(:object) => (String.t(), String.t() -> SdmapReach.Passing.at())
        }

  @doc """
  The `steps` from `from` as a chain follows them: without those that
  are scoped to entities (`unscoped/1`), each with the code that
  intercepts it (`around/3`) and the callbacks of its data
  (`lifecycle/3`, with `scoped`), in the order of the code of `from`
  (`SdmapCore.Query.Flow.in_order/3`). `reads` are sorted in with them:
  for each read of stored data, its step with what belongs to it.
  """
  @spec woven([step()], Element.t(), access(), (String.t() -> [step()]), [[step()]]) :: [step()]
  def woven(steps, from, access, scoped, reads \\ []) do
    own =
      for step <- unscoped(steps),
          do: {elem(step, 0), [step] |> around(from, access) |> lifecycle(access, scoped)}

    keys = for {_link, %Element{id: id, key: key}, _dispatch} <- steps, into: %{}, do: {id, key}

    (own ++ for([step | _] = read <- reads, do: {elem(step, 0), read}))
    |> Flow.in_order(from.attributes["control_flow"], &key(&1, keys, access))
    |> Enum.flat_map(&elem(&1, 1))
  end

  @doc """
  The steps from `from`, each with the code that intercepts the place it
  reaches, `before` and `around` code in front of the step and the other
  code (`after`, `after_returning`, `after_throwing`) behind it: for a
  method, the links to it (and, where the step
  comes from a contract, those to the contract it offers with
  `side: "in"`); for a contract that code uses, those to the clients the
  call goes through (`clients`), then those to the contract with
  `side: "out"` (`SdmapSdk.Aspect.Index.outgoing/2`). Each is a step along its `intercepts` link to the
  code that runs (a method, or an interceptor's component), not by
  dispatch. `runs/1` tells whether a step surely runs.
  """
  @spec around([step()], Element.t(), access()) :: [step()]
  def around(steps, from, access) do
    Enum.flat_map(steps, fn {link, target, _} = step ->
      case interceptors(link, target, from, access) do
        [] ->
          [step]

        links ->
          {first, place, later} = framed(step, links, access)
          first ++ [place | later]
      end
    end)
  end

  # The code in front of a step, the step, and the code behind it.
  defp framed({link, target, dispatch}, links, access) do
    {links, place} = Resolver.runs(links)
    {first, later} = Enum.split_with(links, &before?(elem(&1, 0)))

    {interceptions(first, access), {marked(link, place), target, dispatch},
     interceptions(later, access)}
  end

  @doc """
  The steps along one link from `from`, as `woven/5` puts them, but where
  code that intercepts a step goes on to it (`goes_on?/1`), the step is
  inside that of the code (`t:tree/0`), not behind it.
  """
  @spec nested([step()], Element.t(), access(), (String.t() -> [step()])) :: [tree()]
  def nested(steps, from, access, scoped) do
    Enum.flat_map(steps, fn {link, target, _} = step ->
      wrapped(step, interceptors(link, target, from, access), access, scoped)
    end)
  end

  @doc """
  The method `target` as a step of its own, with the code that intercepts
  it when it is called from outside, as in `nested/4`.
  """
  @spec entered(Element.t(), access()) :: [tree()]
  def entered(target, access) do
    link = %Link{type: "calls", from: target.id, to: target.id}

    links =
      if target.type == "function",
        do: access |> resolve(target.id) |> SdmapReach.Passing.through(nil, nil, target.parent),
        else: []

    {first, _place, later} = framed({link, target, false}, links, access)
    enclosed([{link, target, false, []}], first, later)
  end

  defp wrapped(step, links, access, scoped) do
    {first, place, later} = framed(step, links, access)
    place = for {l, t, d} <- lifecycle([place], access, scoped), do: {l, t, d, []}
    enclosed(place, first, later)
  end

  # A place inside the code in front of it that goes on to it.
  defp enclosed(place, first, later) do
    inside =
      List.foldr(first, place, fn {l, code, d}, inner ->
        if goes_on?(code), do: [{l, code, d, inner}], else: [{l, code, d, []} | inner]
      end)

    inside ++ for {l, code, d} <- later, do: {l, code, d, []}
  end

  @doc """
  The `steps` that may run (`runs/1`): each with whether it is only
  possible, by itself (`possible?` of its link, its element and what the
  step says so far; `nil` leaves it out) or as its link says. What is
  inside a step left out stays.
  """
  @spec likely([tree()], (Link.t(), Element.t(), boolean() -> boolean() | nil)) :: [tree()]
  def likely(steps, possible?) do
    Enum.flat_map(steps, fn {link, target, dispatch, inner} ->
      inner = likely(inner, possible?)

      case {runs(link), possible?.(link, target, dispatch)} do
        {runs, possible} when runs == :never or possible == nil -> inner
        {runs, possible} -> [{link, target, possible or runs == :possible, inner}]
      end
    end)
  end

  @doc "Whether the map knows where a method goes on to what it intercepts."
  @spec goes_on?(Element.t()) :: boolean()
  def goes_on?(%Element{attributes: %{"steps" => steps}}) when is_list(steps),
    do: Enum.any?(steps, &match?(%{"kind" => "proceed", "nodes" => [_ | _]}, &1))

  def goes_on?(_element), do: false

  @typedoc """
  Where a method goes on to what it intercepts: how many of its links it
  follows before, and whether the last of them is the call of a method
  that does so for it.
  """
  @type going_on :: {non_neg_integer(), boolean()}

  @doc """
  The links out of `from` in the order of its code
  (`SdmapCore.Query.Flow.in_order/3`, with `key`), and where among them it
  goes on to what it intercepts, or `nil` if it does not.
  """
  @spec in_order([Link.t()], Element.t(), (String.t() -> String.t() | nil)) ::
          {[Link.t()], going_on() | nil}
  def in_order(links, %Element{attributes: attributes}, key) do
    flow = attributes["control_flow"]
    at = SdmapReach.Order.proceeds(attributes)
    steps = Enum.map(links, &{&1}) ++ if(at, do: [{{:node, at}}], else: [])

    case steps |> Flow.in_order(flow, key) |> Enum.split_while(&match?({%Link{}}, &1)) do
      {before, [_going_on | behind]} ->
        before = Enum.map(before, &elem(&1, 0))
        going_on = {length(before), helped?(List.last(before), flow, at, key)}
        {before ++ Enum.map(behind, &elem(&1, 0)), going_on}

      {all, []} ->
        {Enum.map(all, &elem(&1, 0)), nil}
    end
  end

  defp helped?(%Link{type: "calls", to: to}, flow, at, key),
    do: at in Flow.calls_to(flow, key.(to))

  defp helped?(_link, _flow, _at, _key), do: false

  @doc """
  What a method does along `links`, in this order: `steps` gives those of
  some links, `going_on` is what `in_order/3` found. Where a method
  it calls goes on for it, `:proceed` is in the step to that method.
  """
  @spec out([Link.t()], going_on() | nil, ([Link.t()] -> [{Link.t(), [tree()]}])) :: out()
  def out(links, nil, steps), do: steps.(links)

  def out(links, {n, helped?}, steps) do
    {before, behind} = Enum.split(links, n)
    before = steps.(before)

    with true <- helped?,
         {{link, [{l, method, possible, []}]}, rest} <- List.pop_at(before, -1),
         true <- goes_on?(method) do
      rest ++ [{link, [{l, method, possible, :proceed}]} | steps.(behind)]
    else
      _ -> before ++ [:proceed | steps.(behind)]
    end
  end

  @doc """
  What `from` does, as `out/3`, with the `steps` that a chain follows from
  it, in the order of its code: like `woven/5`, but with what an
  interceptor goes on to inside its step.
  """
  @spec out_of([step()], Element.t(), access(), (String.t() -> [step()])) :: out()
  def out_of(steps, from, access, scoped) do
    steps = unscoped(steps)
    keys = for {_link, %Element{id: id, key: key}, _dispatch} <- steps, into: %{}, do: {id, key}
    by_link = Enum.group_by(steps, &elem(&1, 0))

    {links, going_on} =
      steps |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> in_order(from, &key(&1, keys, access))

    out(links, going_on, fn links ->
      for l <- links, do: {l, nested(by_link[l], from, access, scoped)}
    end)
  end

  # The steps carry most of the elements they lead to, so that their
  # keys need no reading.
  defp key(id, keys, access) do
    with nil <- keys[id], %Element{key: key} <- access.element.(id), do: key
  end

  defp interceptions(links, access) do
    for {l, runs} <- links,
        code = access.element.(l.from),
        code != nil,
        do: {marked(l, runs), code, false}
  end

  # The link of a step that may not run says so in the attribute `runs`,
  # which only the steps of a chain have, not the map.
  defp marked(link, :always), do: link

  defp marked(link, runs),
    do: %{link | attributes: Map.put(link.attributes, "runs", Atom.to_string(runs))}

  @doc """
  Whether a step along `link` runs, as `around/3` found it: `:never` or
  `:possible` where code that intercepts it does not (always) go on to it,
  or for code that itself may not run, else `:always`.
  """
  @spec runs(Link.t()) :: Resolver.runs()
  def runs(%Link{attributes: %{"runs" => "never"}}), do: :never
  def runs(%Link{attributes: %{"runs" => "possible"}}), do: :possible
  def runs(%Link{}), do: :always

  @doc """
  The steps out of a method, as `woven/5` gives them, by place:
  `{before, step, later}` with the code in front of each step that
  intercepts it (`before` and `around`) and that behind it.
  """
  @spec by_place([step()]) :: [{[step()], step(), [step()]}]
  def by_place(steps) do
    {places, _before} =
      Enum.reduce(steps, {[], []}, fn {link, _target, _dispatch} = step, {places, before} ->
        case {link.type == "intercepts", places} do
          {false, _} ->
            {[{Enum.reverse(before), step, []} | places], []}

          {true, [{first, place, later} | rest]} when before == [] ->
            behind(step, {first, place, later}, rest)

          _ ->
            {places, [step | before]}
        end
      end)

    for {before, step, later} <- Enum.reverse(places), do: {before, step, Enum.reverse(later)}
  end

  defp behind({link, _, _} = step, {first, place, later}, rest) do
    if before?(link),
      do: {[{first, place, later} | rest], [step]},
      else: {[{first, place, [step | later]} | rest], []}
  end

  defp before?(%Link{attributes: a}), do: (a["phase"] || "around") in ["before", "around"]

  @doc "The steps without those that never run (`runs/1`)."
  @spec running([step()]) :: [step()]
  def running(steps), do: Enum.reject(steps, fn {link, _, _} -> runs(link) == :never end)

  @doc """
  The `intercepts` links that run where a step along `link` from `from`
  reaches `target`, from the outside in.
  """
  @spec interceptors(Link.t(), Element.t(), Element.t(), access()) :: [Link.t()]
  def interceptors(link, %Element{type: "function"} = target, from, access) do
    offered =
      if contract?(from),
        do: access |> resolve(link.to) |> side("in"),
        else: []

    caller = if from.type == "function", do: from.parent

    own =
      access
      |> resolve(target.id)
      |> SdmapReach.Passing.through(object(access, link), caller, target.parent)

    Resolver.outside_in(offered ++ own)
  end

  def interceptors(link, %Element{} = target, from, access) do
    if contract?(target) and not contract?(from),
      do: Resolver.outgoing(access, %{link | to: target.id}),
      else: []
  end

  defp object(%{object: object}, %Link{type: "calls"} = link), do: object.(link.from, link.to)
  defp object(_access, %Link{type: "calls"}), do: nil
  defp object(_access, link), do: SdmapReach.Passing.entered(link.attributes["beans"])

  # `SdmapSdk.Aspect.Index.resolve/2`, or the access's own `resolve` if it
  # brings one (one that keeps what it resolved).
  defp resolve(%{resolve: resolve}, id), do: resolve.(id)
  defp resolve(access, id), do: Resolver.resolve(access, id)

  @doc """
  The steps with the callbacks that run where a step reads or writes data
  with a `lifecycle` (rule 8): those before the access in front of its
  step, the others after it, each a step along its `intercepts` link to
  the code that runs, as likely as the access itself. After each comes
  what the code accesses for those entities alone (`scoped`, its steps
  along `reads` and `writes` links with `entities`) where they include an
  entity of the access.
  """
  @spec lifecycle([step()], access(), (String.t() -> [step()])) :: [step()]
  def lifecycle(steps, access, scoped \\ fn _ -> [] end) do
    Enum.flat_map(steps, fn {link, _target, possible} = step ->
      {before, later} = Resolver.lifecycle(access, link)
      entities = entities(link)

      code(before, access, possible, scoped, entities) ++
        [step] ++ code(later, access, possible, scoped, entities)
    end)
  end

  defp code(links, access, possible, scoped, entities) do
    for l <- links,
        code = access.element.(l.from),
        code != nil,
        step <- [{l, code, possible} | for_entities(scoped.(code.id), entities, possible)],
        do: step
  end

  defp for_entities(steps, entities, possible) do
    for {l, target, _} <- steps,
        target != nil,
        Enum.any?(l.attributes["entities"] || [], &(&1 in entities)),
        do: {l, target, possible}
  end

  defp entities(%Link{attributes: %{"lifecycle" => list}}) when is_list(list),
    do: for(%{"entity" => e} <- list, do: e)

  defp entities(_link), do: []

  @doc """
  The steps without those along `reads` and `writes` links with
  `entities`: code that accesses data for some entities alone does so
  only where it runs as their callback (rule 8, `lifecycle/3`).
  """
  @spec unscoped([step()]) :: [step()]
  def unscoped(steps), do: Enum.reject(steps, &scoped?/1)

  @doc "Whether a step is along a link with `entities`."
  @spec scoped?(step()) :: boolean()
  def scoped?({%Link{attributes: a}, _target, _possible}), do: Map.has_key?(a, "entities")

  defp side(links, side), do: Enum.filter(links, &(&1.attributes["side"] == side))

  defp contract?(%Element{type: type}), do: SdmapSpec.Contract.concept(type) != nil
end
