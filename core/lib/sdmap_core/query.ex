# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query do
  @moduledoc """
  Small, precise questions to a built map, for people and coding agents
  that should not read the whole map.

  Every function works on an `SdmapCore.Query.Index` of a map, or on its
  elements and links, which it goes through without an index
  (`SdmapCore.Query.Scan`); both give the same results. It knows no plugin. Results
  are sorted by stable keys, so the same map and arguments always give the
  same result, whatever order the elements and links come in. Lists are cut
  to a limit; the result says how many there were in total.

  An element is named by a **reference**: its id, a unique prefix of its id
  of at least 8 digits, `TYPE:KEY` (such as `class:com.example.Foo`),
  `TYPE:NAME` (such as `channel:OrderPlaced`), its key, or its name, tried
  in that order. A reference that matches several
  elements is ambiguous (a Spring bean and its class share their key, for
  example); the candidates are returned.
  """

  alias SdmapCore.Query.{Abstract, Aspects, Chain, Impact, Index, Information, Scan}
  alias SdmapReach, as: Reach
  alias SdmapSdk.{Element, Link}

  # Contracts through which behaviour is reached or reaches out: operations,
  # channels and triggers. Datasets are state, not entries.
  @entry_types ~w(operation channel trigger)
  @max_candidates 20

  @typedoc "The map to ask: an index, or its elements (and links)."
  @type map_data :: Index.t() | [Element.t()]

  @typedoc "A list cut to a limit, with the number of items before the cut."
  @type page(item) :: %{items: [item], total: non_neg_integer()}

  @typedoc "Why a reference names no single element."
  @type ref_error :: {:not_found, String.t()} | {:ambiguous, String.t(), [Element.t()]}

  @typedoc """
  Why `impact/4` or `path/5` cannot start from an element: it is none of
  the types they take (see `impact/4`).
  """
  @type flow_error :: ref_error() | {:no_start, Element.t()}

  @typedoc "One step of `links/4`: how deep, which way, which link, from which element, to which one."
  @type hop :: %{
          depth: pos_integer(),
          direction: :in | :out,
          link: Link.t(),
          via: Element.t(),
          element: Element.t()
        }

  @typedoc "An element with its parents and its number of links by direction and type."
  @type detail :: %{
          element: Element.t(),
          ancestors: [Element.t()],
          links_out: %{String.t() => pos_integer()},
          links_in: %{String.t() => pos_integer()}
        }

  @doc "The element types that `entries/5` lists."
  @spec entry_types() :: [String.t()]
  def entry_types, do: @entry_types

  @doc """
  Elements whose key or name contains `term`, ignoring case. Exact matches
  come first, then those that start with the term, then the rest; within
  each, by key and id. Option `types` keeps only elements of these types.
  """
  @spec find(map_data(), String.t(), [String.t()], pos_integer()) :: page(Element.t())
  def find(elements, term, types, limit) when is_list(elements),
    do: Scan.find(elements, term, types, limit)

  def find(%Index{} = index, term, types, limit) do
    needle = String.downcase(term)

    # Candidates come sorted by key and id, so each rank keeps that order
    # and only the first `limit` of each are kept.
    {counts, firsts} =
      index
      |> Index.candidates(needle, types)
      |> Enum.reduce({{0, 0, 0}, {[], [], []}}, fn {id, _key, lk, ln}, {counts, firsts} ->
        # Every candidate contains the needle.
        rank =
          cond do
            lk == needle or ln == needle -> 0
            :binary.part(lk, 0, min(byte_size(needle), byte_size(lk))) == needle -> 1
            :binary.part(ln, 0, min(byte_size(needle), byte_size(ln))) == needle -> 1
            true -> 2
          end

        n = elem(counts, rank)
        counts = put_elem(counts, rank, n + 1)

        if n < limit,
          do: {counts, put_elem(firsts, rank, [id | elem(firsts, rank)])},
          else: {counts, firsts}
      end)

    ids =
      firsts |> Tuple.to_list() |> Enum.flat_map(&Enum.reverse/1) |> Enum.take(limit)

    %{items: Index.elements(index, ids), total: counts |> Tuple.to_list() |> Enum.sum()}
  end

  @typedoc """
  The references that `complete/3` found: the first `limit` of them, how
  many there are, and the longest prefix that all of them share.
  """
  @type completion :: %{items: [String.t()], total: non_neg_integer(), common: String.t()}

  @doc """
  The references that start with `word`, ignoring case, for completing a
  reference on the command line: the names and keys of the elements, each
  once, sorted by their bytes and cut to `limit`. `common` is the longest
  prefix that all of them share, even those cut off, so that a shell can
  complete that far. An empty word, and references with control
  characters, which a shell cannot complete, give none.
  """
  @spec complete(map_data(), String.t(), pos_integer()) :: completion()
  def complete(elements, word, limit) when is_list(elements),
    do: Scan.complete(elements, word, limit)

  def complete(%Index{}, "", _limit), do: Scan.completion([], 0)

  def complete(%Index{} = index, word, limit) do
    needle = String.downcase(word)
    candidates = Index.candidates(index, needle, [])

    keys = for {_id, key, lk, _ln} <- candidates, String.starts_with?(lk, needle), do: key

    # Names are not in the candidates; only the elements whose name
    # matches are read.
    names =
      index
      |> Index.elements(for {id, _, _, ln} <- candidates, String.starts_with?(ln, needle), do: id)
      |> Enum.map(& &1.name)

    Scan.completion(keys ++ names, limit)
  end

  @doc "Resolves a reference to one element."
  @spec resolve(map_data(), String.t()) :: {:ok, Element.t()} | {:error, ref_error()}
  def resolve(elements, ref) when is_list(elements),
    do: Scan.resolve(elements, ref)

  def resolve(%Index{} = index, ref) do
    lookups = [
      fn -> index |> Index.element(ref) |> List.wrap() end,
      fn -> if byte_size(ref) >= 8, do: Index.with_id_prefix(index, ref), else: [] end,
      fn -> Index.refs(index, :type_key, ref) end,
      fn -> typed(index, ref) end,
      fn -> Index.refs(index, :key, ref) end,
      fn -> Index.refs(index, :name, ref) end
    ]

    Enum.find_value(lookups, {:error, {:not_found, ref}}, fn lookup ->
      case lookup.() |> sort() do
        [] -> nil
        [one] -> {:ok, one}
        many -> {:error, {:ambiguous, ref, Enum.take(many, @max_candidates)}}
      end
    end)
  end

  # `TYPE:NAME`, from the names the index holds.
  defp typed(index, ref) do
    case String.split(ref, ":", parts: 2) do
      [type, name] -> index |> Index.refs(:name, name) |> Enum.filter(&(&1.type == type))
      _ -> []
    end
  end

  @doc """
  One element with its chain of parents (the outermost first) and the
  number of its outgoing and incoming links by type.
  """
  @spec show(map_data(), [Link.t()], String.t()) :: {:ok, detail()} | {:error, ref_error()}
  def show(elements, links, ref) when is_list(elements),
    do: Scan.show(elements, links, ref)

  def show(%Index{} = index, _links, ref) do
    with {:ok, element} <- resolve(index, ref) do
      {:ok,
       %{
         element: element,
         ancestors: ancestors(element, index, []),
         links_out: index |> Index.links(:out, element.id) |> Enum.frequencies_by(& &1.type),
         links_in: index |> Index.links(:in, element.id) |> Enum.frequencies_by(& &1.type)
       }}
    end
  end

  defp ancestors(%{parent: nil}, _index, acc), do: acc

  defp ancestors(%{parent: parent}, index, acc) do
    case Index.element(index, parent) do
      nil -> acc
      p -> ancestors(p, index, [p | acc])
    end
  end

  @doc """
  The elements reached from one element over its links, breadth first, up
  to `depth` steps: `direction` `:out` follows links from it, `:in` to it,
  `:both` either way. `types` keeps only links of these types (all if
  empty). Each element is reached once, at its smallest depth; per depth,
  hops are sorted by direction, link type, key and id.
  """
  @spec links(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(hop())} | {:error, ref_error()}
  def links(elements, links, ref, opts) when is_list(elements),
    do: Scan.links(elements, links, ref, opts)

  def links(%Index{} = index, _links, ref, opts) do
    with {:ok, start} <- resolve(index, ref) do
      directions = directions(Keyword.get(opts, :direction, :out))
      step = &links_of(index, &1, &2, opts[:types])

      hops =
        walk(
          [start],
          1,
          Keyword.get(opts, :depth, 1),
          directions,
          step,
          index,
          %{start.id => true},
          []
        )

      {:ok, start, page(hops, Keyword.get(opts, :limit, 50))}
    end
  end

  defp links_of(index, direction, id, types),
    do: for(l <- Index.links(index, direction, id), types in [nil, []] or l.type in types, do: l)

  defp directions(:both), do: [:in, :out]
  defp directions(direction), do: [direction]

  defp walk([], _depth, _max, _dirs, _step, _index, _seen, acc), do: acc

  defp walk(_frontier, depth, max, _dirs, _step, _index, _seen, acc) when depth > max,
    do: acc

  defp walk(frontier, depth, max, dirs, step, index, seen, acc) do
    candidates =
      for via <- frontier,
          dir <- dirs,
          link <- step.(dir, via.id),
          other = Index.element(index, if(dir == :out, do: link.to, else: link.from)),
          other != nil,
          do: %{depth: depth, direction: dir, link: link, via: via, element: other}

    {hops, seen} =
      candidates
      |> Enum.sort_by(&{&1.direction, &1.link.type, &1.element.key, &1.element.id, &1.via.id})
      |> Enum.reduce({[], seen}, fn hop, {hops, seen} ->
        if Map.has_key?(seen, hop.element.id),
          do: {hops, seen},
          else: {[hop | hops], Map.put(seen, hop.element.id, true)}
      end)

    hops = Enum.reverse(hops)
    walk(Enum.map(hops, & &1.element), depth + 1, max, dirs, step, index, seen, acc ++ hops)
  end

  @typedoc """
  One step of `chain/4`: how deep, the link followed (a `calls` link or a
  realization link), the element it came from and the element reached;
  `seen` if the element was already expanded earlier in the chain (it is
  then not expanded again), `ends` for a contract that ends the chain
  (stored `data` and `configuration`), `dispatch` for a method that a
  `calls` link with `dispatch: true` may reach instead of the method it
  leads to (`link` is then that `calls` link), `resumed` for code that
  intercepts the steps before it, where it goes on behind them.
  """
  @type step :: %{
          depth: pos_integer(),
          link: Link.t(),
          via: Element.t(),
          element: Element.t(),
          seen: boolean(),
          ends: boolean(),
          dispatch: boolean(),
          resumed: boolean()
        }

  @doc """
  The chain of interactions from one element, as the specification's
  "Following a chain" describes it, depth first: from code, its `calls`,
  each followed, if the call is marked
  `dispatch: true`, by the methods that override or implement the called
  one, directly or further down (following `overrides` and `implements`
  links backwards, by key), and
  the contracts it realizes with role `out`, all in the order of the
  code (`SdmapCore.Query.Flow.in_order/3`; where the control flow does
  not place them, calls in their `order`, then by key, then the
  contracts by link type and key); from a contract, the code that
  realizes a contract with the same contract id, or one that a `matches`
  link joins with it, with role `in`, in this map (by link type and key),
  and from an interaction then the classes and data types it `carries`
  (by key).
  A `configuration` contract ends the chain; so does a `data` contract,
  unless a `trigger` stands for data arriving there, and then the chain
  goes on to the code that handles it (`SdmapReach`). Each element is expanded once; a later step to it is marked
  `seen`. Steps deeper than `depth` (default 8) are left out. Code of an
  artifact that several applications contain is followed in the
  application the chain is in (rule 9, `SdmapReach.own/3`), and expanded
  once for each.

  With the option `abstract`, a function that gives the element showing an
  element in a view with abstractions (or `nil`), the chain goes from
  contract to contract instead, with conditions, as
  `SdmapCore.Query.Abstract` describes; it reads the whole map, since only
  the methods hold the control flow. There the option `label`, a function
  of a method, gives the text that names it in a step's `after` and
  `calls` (default: its name).
  """
  @spec chain(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(step())} | {:error, ref_error()}
  def chain(elements, links, ref, opts) when is_list(elements),
    do: Scan.chain(elements, links, ref, opts)

  def chain(%Index{} = index, _links, ref, opts) do
    with {:ok, start} <- resolve(index, ref) do
      max = Keyword.get(opts, :depth, 8)
      homes = Index.homes(index)
      home = Reach.home(start, homes)

      steps =
        case Keyword.get(opts, :abstract) do
          nil ->
            Chain.steps(
              start,
              home,
              %{
                out: fn element, home ->
                  element
                  |> next(home, index)
                  |> Aspects.out_of(element, aspect_access(index), &scoped(&1, index))
                end,
                behind: &behind(&1, &2, &3, &4, index),
                ends?: &Reach.ends?(&1, reach(index))
              },
              max
            )

          owner ->
            access = %{
              next: fn element, home ->
                reads = for step <- reads(element, home, index), do: [step]
                steps(element, home, index, reads)
              end,
              home: home,
              behind: &Reach.behind(&1, &2, fn id -> Index.element(index, id) end, homes),
              element: &Index.element(index, &1),
              owner: owner,
              label: Keyword.get(opts, :label, & &1.name),
              ends?: &Reach.ends?(&1, reach(index))
            }

            Abstract.chain(start, access, max)
        end

      {:ok, start, page(steps, Keyword.get(opts, :limit, 50))}
    end
  end

  # The steps along the reads links of a method that a chain in the
  # application `home` follows, by the key of the contract.
  defp reads(method, home, index) do
    for l <- own(Index.links(index, :out, method.id), home, index),
        l.type == "reads",
        table = Index.element(index, l.to),
        table != nil do
      {l, table, false}
    end
    |> Enum.sort_by(fn {_, t, _} -> {t.key, t.id} end)
  end

  # What a step leads to from an element, each with whether it is reached
  # by dispatch: for code, its calls (each followed by the methods it may be
  # dispatched to) and the contracts it uses; for a contract, the code that
  # offers a contract of the same id, and for an interaction then the
  # information it carries.
  # The steps from an element with the code that intercepts them (rule 7)
  # and the callbacks of their data (rule 8), in the order of its code,
  # together with `reads`: for each read its step with what belongs to it.
  defp steps(element, home, index, reads) do
    element
    |> next(home, index)
    |> Aspects.woven(element, aspect_access(index), &scoped(&1, index), reads)
  end

  # The steps of code along `reads` and `writes` links with `entities`.
  defp scoped(id, index) do
    for l <- Index.links(index, :uses, id),
        Map.has_key?(l.attributes, "entities"),
        do: {l, Index.element(index, l.to), false}
  end

  defp next(element, home, index) do
    if SdmapSpec.Contract.concept(element.type) == nil do
      links = Index.links(index, :calls, element.id) ++ Index.links(index, :uses, element.id)
      for l <- own(links, home, index), step <- served(l, index, home), do: step
    else
      {_ends, contracts} = Reach.from(element, reach(index))

      for c <- contracts,
          l <- Index.links(index, :offered, c.id),
          m = Index.element(index, l.from),
          SdmapSpec.Contract.concept(m.type) == nil do
        {l, m, false}
      end
      |> Enum.uniq_by(fn {l, m, _} -> {l.type, m.id} end)
      |> Enum.sort_by(fn {l, m, _} -> {l.type, m.key, m.id} end)
      |> Kernel.++(carried(element, index))
    end
  end

  # Where a chain is at what a step leads to (`t:SdmapReach.home/0`):
  # behind a contract, the application of the code that receives it (rule
  # 9), with the calls that serve this entry.
  defp behind(element, link, target, home, index) do
    cond do
      SdmapSpec.Contract.concept(element.type) != nil ->
        Reach.behind(link, home, &Index.element(index, &1), Index.homes(index))

      SdmapSpec.Contract.concept(target.type) != nil ->
        Reach.application(home)

      true ->
        home
    end
  end

  # The `carries` links of an interaction to the information it takes in
  # or gives out, by the key of the class or data type, then its id.
  defp carried(%Element{type: "interaction"} = element, index) do
    for l <- Index.links(index, :out, element.id),
        l.type == "carries",
        target = Index.element(index, l.to),
        target != nil do
      {l, target, false}
    end
    |> Enum.sort_by(fn {l, t, _} -> {t.key, l.to} end)
  end

  defp carried(_element, _index), do: []

  # How `SdmapReach` reads the index.
  defp reach(index) do
    %{
      same: &Index.contracts(index, &1),
      matched: fn contract ->
        for l <- Index.links(index, :out, contract.id) ++ Index.links(index, :in, contract.id),
            l.type == "matches",
            other = Index.element(index, if(l.from == contract.id, do: l.to, else: l.from)),
            other != nil,
            do: other
      end,
      offers: fn contract ->
        for l <- Index.links(index, :offered, contract.id), do: {l, Index.element(index, l.from)}
      end
    }
  end

  # Where a link leads: to its element, and for a call marked
  # `dispatch: true` to the methods it may reach instead (see
  # `SdmapReach.Dispatch.followed/4`): those overriding the called method,
  # directly or further down, and of those with code only the ones that
  # the places of the call reach, where the index knows them. Methods that
  # are `known?` (by id) are left out before they are read.
  defp followed(link, index, known? \\ fn _id -> false end)

  defp followed(%Link{type: "calls", attributes: %{"dispatch" => true}} = link, index, known?) do
    reached = Index.reaches(index, link.from, link.to)
    below = Index.memo(index, {:below, link.to}, fn -> below(link.to, index) end)
    code? = &code?(Index.element(index, &1))

    link
    |> SdmapReach.Dispatch.followed(reached, Enum.reject(below, known?), code?)
    |> Enum.reject(known?)
    |> Enum.flat_map(&List.wrap(Index.element(index, &1)))
    |> Enum.sort_by(&{&1.id != link.to, &1.key, &1.id})
    |> Enum.map(&{link, &1, &1.id != link.to})
  end

  defp followed(link, index, known?) do
    if link.type == "calls" and known?.(link.to),
      do: [],
      else: [{link, Index.element(index, link.to), false}]
  end

  # Where a link leads a chain in `home`: of a method that the entry of the
  # chain names, only to what serves this entry. That is told by all the
  # methods the link leads to, the `known?` ones included.
  defp served(link, index, home, known? \\ fn _id -> false end)

  defp served(%Link{from: from} = link, index, {_, calls} = home, known?)
       when is_map_key(calls, from) do
    for {l, t, _} = step <- link |> followed(index) |> Reach.serving(home),
        l.type != "calls" or not known?.(t.id),
        do: step
  end

  defp served(link, index, _home, known?), do: followed(link, index, known?)

  defp code?(%Element{attributes: attributes}), do: is_map(attributes["control_flow"])
  defp code?(nil), do: false

  defp below(id, index),
    do: id |> overriders(index, MapSet.new([id])) |> MapSet.delete(id) |> MapSet.to_list()

  defp overriders(id, index, seen) do
    index
    |> Index.overriders(id)
    |> Enum.reduce(seen, fn from, seen ->
      if MapSet.member?(seen, from),
        do: seen,
        else: overriders(from, index, MapSet.put(seen, from))
    end)
  end

  @doc """
  What an element sets off and what sets it off, as
  `SdmapCore.Query.Impact` describes: `upstream`, the entries from which it
  can be reached (`SdmapCore.Query.Impact.triggers/2`); `downstream`, the
  contracts it reads, writes, requests and sends to, directly or further
  on (`SdmapCore.Query.Impact.effects/2`), with `repeated`: where else on
  the way such an effect is made too. Both cover the whole map, without
  a depth; `cut` is `true` if a search stopped at its bound. On a list of
  elements, the query indexes them first, so both give the same result.

  The element is a method or a contract, or stands for several (`starts`):
  a class for its methods, a component for the methods of the class it
  `represents`, a data type for the operations that carry it (`carries`
  links). Then both lists hold what any of them sets off or is set off
  by.
  """
  @spec impact(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok,
           %{
             element: Element.t(),
             starts: [Element.t()],
             upstream: [Impact.trigger()],
             downstream: [Impact.effect()],
             repeated: [Impact.repeated()],
             information: [Information.entry()],
             cut: boolean()
           }}
          | {:error, flow_error()}
  def impact(elements, links, ref, opts) when is_list(elements),
    do: indexed(elements, links, &impact(&1, [], ref, opts))

  # The searches read the same rows again and again: from files, each is
  # read once (see `SdmapCore.Query.Index.cached/2`).
  def impact(%Index{} = index, _links, ref, _opts), do: Index.cached(index, &impact_in(&1, ref))

  defp impact_in(index, ref) do
    with {:ok, element} <- resolve(index, ref),
         {:ok, starts} <- starts(index, element) do
      brief = Index.brief(index)
      access = impact_access(brief)
      targets = Index.elements(brief, Enum.map(starts, & &1.id))
      up = Impact.triggers(targets, access)
      down = targets |> Enum.flat_map(&entered(&1, brief)) |> Impact.effects(access)
      # The methods of the answer, with the control flow the searches leave out.
      whole = fn found -> %{found | via: Index.elements(index, Enum.map(found.via, & &1.id))} end

      information =
        Information.of(element, %{
          incoming: &Index.links(index, :in, &1),
          element: &Index.element(index, &1)
        })

      {:ok,
       %{
         element: element,
         starts: starts,
         upstream: Enum.map(up.triggers, whole),
         downstream: Enum.map(down.effects, whole),
         repeated: Enum.map(down.repeated, whole),
         information: information,
         cut: up.cut or down.cut
       }}
    end
  end

  @typedoc """
  One piece of cross-cutting behaviour at a place (see `aspects/4`): the
  method or contract it runs at, the `intercepts` link that applies there
  (to the place itself or to an element the place is within) and the
  code that runs (`nil` if the map does not hold it).
  """
  @type interceptor :: %{place: Element.t(), link: Link.t(), code: Element.t() | nil}

  @doc """
  The cross-cutting behaviour of an element (see the specification's
  "Cross-cutting behaviour"), both ways:

    * `interceptors`: what intercepts it, by place: for a method or a
      contract, itself; for a class, its objects (callbacks), then its
      methods; for a component, the
      methods of the class it `represents`. Places are sorted by key and
      id, the interceptors of each from the outside in
      (`SdmapSdk.Aspect.Index.outside_in/1`), as
      `SdmapSdk.Aspect.Index.resolve/2` finds them;
    * `places`: where it intercepts, if it is the code that runs (the
      `from` of `intercepts` links): the methods and contracts, sorted by
      key and id.

  Both are cut to the option `limit` (default 50) and give their total.
  """
  @spec aspects(map_data(), [Link.t()], String.t(), keyword()) ::
          {:ok,
           %{element: Element.t(), interceptors: page(interceptor()), places: page(Element.t())}}
          | {:error, ref_error()}
  def aspects(elements, links, ref, opts) when is_list(elements),
    do: indexed(elements, links, &aspects(&1, [], ref, opts))

  def aspects(%Index{} = index, _links, ref, opts) do
    with {:ok, element} <- resolve(index, ref) do
      access = Index.aspect_access(index)
      limit = Keyword.get(opts, :limit, 50)

      interceptors =
        for place <- aspect_places(index, element),
            l <- SdmapSdk.Aspect.Index.resolve(access, place.id),
            do: %{place: place, link: l, code: Index.element(index, l.from)}

      places = index |> Index.elements(Index.places(index, element.id)) |> sort()

      {:ok,
       %{element: element, interceptors: page(interceptors, limit), places: page(places, limit)}}
    end
  end

  # For a class, the class itself comes first: callbacks stand for its
  # objects (`mechanism: callback`), not for its methods.
  defp aspect_places(index, element) do
    methods =
      case starts(index, element) do
        {:ok, starts} when element.type != "data_type" -> sort(starts)
        _ -> []
      end

    if element.type == "unit", do: [element | methods], else: methods
  end

  # A start with the methods that intercept it when it is called from
  # outside (rule 7): their effects are the start's too.
  defp entered(start, index),
    do: start |> Aspects.entered(Index.aspect_access(index))

  @doc """
  The paths from one element to another, as `SdmapCore.Query.Impact.path/4`
  describes, each with the start it begins at (`from`, see `impact/4` for
  elements that stand for several); `reverse` says, where there is none,
  whether there is one the other way. Option `depth` (default 8): the
  most links followed, calls included.
  """
  @spec path(map_data(), [Link.t()], String.t(), String.t(), keyword()) ::
          {:ok, %{from: Element.t(), to: Element.t(), paths: [map()], reverse: boolean()}}
          | {:error, flow_error()}
  def path(elements, links, from, to, opts) when is_list(elements),
    do: indexed(elements, links, &path(&1, [], from, to, opts))

  def path(%Index{} = index, _links, from_ref, to_ref, opts) do
    with {:ok, from} <- resolve(index, from_ref),
         {:ok, froms} <- starts(index, from),
         {:ok, to} <- resolve(index, to_ref),
         {:ok, tos} <- starts(index, to) do
      access = impact_access(index)
      depth = Keyword.get(opts, :depth, 8)
      paths = all_paths(froms, tos, access, depth)
      reverse = paths == [] and all_paths(tos, froms, access, depth) != []
      {:ok, %{from: from, to: to, paths: paths, reverse: reverse}}
    end
  end

  defp indexed(elements, links, fun) do
    index = Index.new(elements, links)

    try do
      fun.(index)
    after
      Index.delete(index)
    end
  end

  defp all_paths(froms, tos, access, depth) do
    for from <- froms, p <- Impact.path(from, tos, access, depth), do: Map.put(p, :from, from)
  end

  # The methods and contracts an element stands for, sorted by key and id.
  defp starts(index, element) do
    cond do
      element.type == "function" or SdmapSpec.Contract.concept(element.type) != nil ->
        {:ok, [element]}

      element.type == "unit" ->
        {:ok, methods_of(index, element)}

      element.type == "component" ->
        {:ok, represented_methods(index, element)}

      element.type == "data_type" ->
        {:ok, carriers(index, element)}

      true ->
        {:error, {:no_start, element}}
    end
  end

  defp represented_methods(index, component) do
    for(
      l <- Index.links(index, :out, component.id),
      l.type == "represents",
      class = Index.element(index, l.to),
      class != nil and class.type == "unit",
      m <- methods_of(index, class),
      do: m
    )
    |> sort()
  end

  # The operations that carry a data type (`carries` links).
  defp carriers(index, data_type) do
    for(
      l <- Index.links(index, :in, data_type.id),
      l.type == "carries",
      op = Index.element(index, l.from),
      op != nil,
      do: op
    )
    |> Enum.uniq_by(& &1.id)
    |> sort()
  end

  # The methods of a class: those whose key starts with its key and `#`,
  # found in the search rows without reading every element.
  defp methods_of(index, class) do
    prefix = class.key <> "#"

    ids =
      for {id, key, _, _} <- Index.candidates(index, String.downcase(prefix), ["function"]),
          String.starts_with?(key, prefix),
          do: id

    index |> Index.elements(ids) |> Enum.filter(&(&1.parent == class.id)) |> sort()
  end

  @effect_links ~w(requests publishes writes reads)
  @offer_links ~w(exposes listens handles)

  # How `SdmapCore.Query.Impact` reads the index.
  defp impact_access(index) do
    reach = reach(index)
    aspects = memoized_aspects(index)
    homes = Index.homes(index)

    %{
      element: &Index.element(index, &1),
      home: &Reach.home(&1, homes),
      behind: &Reach.behind(&1, &2, fn id -> Index.element(index, id) end, homes),
      others: &others(&1, &2, index, homes),
      outgoing: &outgoing(&1, index, aspects, &2, &3),
      receivers: &receivers(&1, reach, aspects),
      ends?: &Reach.ends?(&1, reach),
      callers: &callers(&1, index),
      users: fn contract ->
        for c <- Reach.to(contract, reach),
            l <- Index.links(index, :in, c.id),
            l.type in @effect_links,
            m = Index.element(index, l.from),
            m != nil and m.type == "function",
            do: m
      end,
      offered: fn method ->
        for l <- Index.links(index, :out, method.id),
            l.type in @offer_links,
            c = Index.element(index, l.to),
            c != nil,
            do: c
      end,
      entry?: &Index.exposed?(index, &1.id)
    }
  end

  # The links of code that a chain in the application `home` follows
  # (rule 9).
  defp own(links, nil, _index), do: links
  defp own(links, home, index), do: Reach.own(links, home, &{&1, Index.element(index, &1.to)})

  # The applications a chain is not in if a method uses a contract (rule
  # 9); only a map in which applications share code has any.
  defp others(_method, _contract, _index, []), do: []

  defp others(method, contract, index, _homes) do
    steps = for l <- Index.links(index, :out, method.id), do: {l, Index.element(index, l.to)}
    Reach.others(steps, contract)
  end

  # What a method does (`t:SdmapCore.Query.Aspects.out/0`), each step with
  # whether it is only possible, read in the order the index holds. What
  # intercepts a method depends on its caller, so only a method that
  # nothing intercepts is left out where it is `known?`.
  defp outgoing(method, index, aspects, known?, home) do
    known? = &(known?.(&1) and aspects.resolve.(&1) == [])

    index
    |> Index.steps(method.id)
    |> Aspects.out(Index.going_on(index, method.id), fn links ->
      for link <- own(links, home, index),
          link.type == "calls" or link.type in @effect_links,
          steps = onward(link, method, index, aspects, known?, home),
          steps != [],
          do: {link, steps}
    end)
  end

  # What a method does along one of its links: the step, or for a
  # dispatched call the steps, with the code that intercepts them (rule 7)
  # and the callbacks of their data (rule 8).
  defp onward(link, method, index, aspects, known?, home) do
    sure = sure(index, link, home)

    steps =
      if link.type == "reads",
        do: [{link, Index.element(index, link.to), false}],
        else: served(link, index, home, known?)

    steps
    |> Enum.filter(fn {_link, target, _dispatch} -> target != nil end)
    |> Aspects.nested(method, aspects, &scoped(&1, index))
    |> Aspects.likely(fn l, target, dispatch ->
      (dispatch and target.id not in sure) or l.attributes["handed"] == true
    end)
  end

  # The methods that receive a contract, each with the code that
  # intercepts it there (rule 7). Those that
  # run while the sender waits come before the listeners that run later
  # (`Impact.later/1`), as they run: what both do is found at the first.
  defp receivers(contract, reach, aspects) do
    contract
    |> Reach.offerers(reach)
    |> Enum.sort_by(fn {link, _method, possible} -> {possible, Impact.later(link) != nil} end)
    |> Enum.map(fn {link, _method, possible} = receiver ->
      {link,
       [receiver]
       |> Aspects.nested(contract, aspects, fn _id -> [] end)
       |> Aspects.likely(fn l, code, _dispatch ->
         if l.type != "intercepts" or code.type == "function", do: possible
       end)}
    end)
    |> Enum.reject(fn {_link, steps} -> steps == [] end)
  end

  # The aspect access of the index, which resolves what intercepts an
  # element once per question; without `intercepts` links in the map,
  # nothing does.
  defp memoized_aspects(index) do
    access = Index.aspect_access(index)

    resolve =
      if Index.intercepts?(index),
        do:
          &Index.memo(index, {:aspects, &1}, fn -> SdmapSdk.Aspect.Index.resolve(access, &1) end),
        else: fn _id -> [] end

    Map.put(aspect_access(index), :resolve, resolve)
  end

  defp aspect_access(index),
    do: index |> Index.aspect_access() |> Map.put(:object, &Index.object(index, &1, &2))

  # The ids of the methods that call a method, directly or by dispatch
  # (through a `calls` link with `dispatch: true` to a method it overrides
  # or implements, directly or further up), sorted: those `followed/2`
  # leads from to the method.
  defp callers(method, index) do
    direct =
      for l <- Index.links(index, :in, method.id),
          l.type == "calls",
          l.attributes["dispatch"] != true or not code?(method) or all?(index, l),
          do: l.from

    dispatched =
      for up <- overridden(method.id, index, MapSet.new([method.id])),
          up != method.id,
          l <- Index.links(index, :in, up),
          l.type == "calls" and l.attributes["dispatch"] == true,
          not code?(method) or all?(index, l),
          do: l.from

    # Code that intercepts runs where it intercepts (rule 7), so those
    # places lead to it as a call would.
    (direct ++ dispatched ++ Index.reaching(index, method.id) ++ Index.places(index, method.id))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The methods that a dispatched call reaches for sure, as far as the map
  # proves it: the one it reaches alone, also for the entry of the chain,
  # or those it runs for each bean that its method is entered on.
  defp sure(index, %Link{type: "calls", attributes: %{"dispatch" => true}} = link, home) do
    reached = Index.reaches(index, link.from, link.to) || []

    named =
      case home do
        {_, calls} -> Map.get(calls, link.from, reached)
        _ -> reached
      end

    case Enum.filter(reached, &(&1 in named)) do
      [one] -> [one]
      _ -> Index.certain(index, link.from, link.to)
    end
  end

  defp sure(_index, _link, _home), do: []

  # Whether the dispatched call of the link may reach every method that
  # overrides or implements the called one: the index does not name those
  # it reaches.
  defp all?(index, link), do: Index.reaches(index, link.from, link.to) == nil

  defp overridden(id, index, seen) do
    index
    |> Index.links(:out, id)
    |> Enum.filter(&(&1.type in ["overrides", "implements"]))
    |> Enum.reduce(seen, fn l, seen ->
      if MapSet.member?(seen, l.to),
        do: seen,
        else: overridden(l.to, index, MapSet.put(seen, l.to))
    end)
  end

  @doc """
  The contracts of the system that behaviour runs through: the operations
  it serves or requests (such as HTTP endpoints), the channels it listens
  on or sends to, and the triggers that start it (such as schedules), each
  with the methods that realize it (sorted by key and id).
  Entries are sorted by type, key and id. `types` keeps only these types.

  By default, only the map's **exposed** contracts are listed (see the
  technology `java` and `SdmapSpec.Contract.exposed/2`): the public API of
  code (`java` and `beam` contracts) is left out unless the map has no
  other contracts, as a library has none; the result then has
  `fallback: true`. Options:

    * `technologies`: only contracts of these technologies, `java` and
      `beam` included if named; no fallback then
    * `exported`: only `java` contracts whose package the module exports
      (attribute `exported`); other technologies are kept
    * `all`: all contracts, the public API of code included, as a view of the
      code without abstractions shows them; no fallback then
  """
  @spec entries(map_data(), [Link.t()], [String.t()], pos_integer(), keyword()) ::
          %{
            items: [%{element: Element.t(), methods: [Element.t()]}],
            total: non_neg_integer(),
            fallback: boolean()
          }
  def entries(data, links, types, limit, opts \\ []) do
    # Entries are chosen by their heads; only the page is read from an index.
    {heads, read} =
      case data do
        elements when is_list(elements) ->
          {elements |> Scan.entries(links) |> Enum.map(&head/1), & &1.entry}

        %Index{} = index ->
          {Index.entry_heads(index), &Index.entry(index, &1)}
      end

    {chosen, fallback} =
      chosen(heads, Keyword.get(opts, :technologies, []), Keyword.get(opts, :all, false))

    exported_only? = Keyword.get(opts, :exported, false)

    page =
      chosen
      |> Enum.filter(
        &((types == [] or &1.type in types) and (not exported_only? or exported?(&1)))
      )
      |> page(limit)

    page
    |> Map.put(:items, page.items |> Enum.map(read) |> Enum.reject(&is_nil/1))
    |> Map.put(:fallback, fallback)
  end

  defp head(entry) do
    %{
      type: entry.element.type,
      technology: get_in(entry.element.attributes, ["contract", "technology"]),
      exported: get_in(entry.element.attributes, ["java", "exported"]) == true,
      entry: entry
    }
  end

  # The contracts to list and whether that is the fallback to the API of
  # code.
  defp chosen(all, [], true), do: {all, false}

  defp chosen(all, [], false) do
    exposed = SdmapSpec.Contract.exposed(all, & &1.technology)
    {exposed, exposed != [] and Enum.all?(exposed, &SdmapSpec.Contract.api?(&1.technology))}
  end

  defp chosen(all, techs, _all?), do: {Enum.filter(all, &(&1.technology in techs)), false}

  defp exported?(head), do: head.technology != "java" or head.exported

  defp sort(elements), do: Enum.sort_by(elements, &{&1.key, &1.id})

  defp page(items, limit), do: %{items: Enum.take(items, limit), total: length(items)}
end
