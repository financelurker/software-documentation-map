# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Scan do
  @moduledoc """
  The questions of `SdmapCore.Query` answered by going through lists of
  elements and links, without an index: for one question to a map that was
  just read, where building an `SdmapCore.Query.Index` would cost more than
  the question. The results are the same as with an index; a property test
  checks it.
  """

  alias SdmapCore.Query.{Abstract, Aspects, Chain, Dispatched}
  alias SdmapReach, as: Reach
  alias SdmapSdk.{Element, Link}

  # Realization links lead from the code to the contract it realizes.
  @entry_links SdmapSpec.Contract.realization_links()

  # Contracts through which behaviour is reached or reaches out: operations,
  # channels and triggers. Datasets are state, not entries.
  @entry_types ~w(operation channel trigger)
  @max_candidates 20

  @typedoc "A list cut to a limit, with the number of items before the cut."
  @type page(item) :: %{items: [item], total: non_neg_integer()}

  @typedoc "Why a reference names no single element."
  @type ref_error :: {:not_found, String.t()} | {:ambiguous, String.t(), [Element.t()]}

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

  @doc """
  Elements whose key or name contains `term`, ignoring case. Exact matches
  come first, then those that start with the term, then the rest; within
  each, by key and id. Option `types` keeps only elements of these types.
  """
  @spec find([Element.t()], String.t(), [String.t()], pos_integer()) :: page(Element.t())
  def find(elements, term, types, limit) do
    needle = String.downcase(term)

    elements
    |> of_types(types)
    |> Enum.flat_map(fn e ->
      case rank(e, needle) do
        nil -> []
        rank -> [{{rank, e.key, e.id}, e}]
      end
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
    |> page(limit)
  end

  defp rank(e, needle) do
    texts = [String.downcase(e.key), String.downcase(e.name)]

    cond do
      needle in texts -> 0
      Enum.any?(texts, &String.starts_with?(&1, needle)) -> 1
      Enum.any?(texts, &String.contains?(&1, needle)) -> 2
      true -> nil
    end
  end

  @doc """
  The names and keys that start with `word`, ignoring case (see
  `SdmapCore.Query.complete/3`).
  """
  @spec complete([Element.t()], String.t(), pos_integer()) :: %{
          items: [String.t()],
          total: non_neg_integer(),
          common: String.t()
        }
  def complete(_elements, "", limit), do: completion([], limit)

  def complete(elements, word, limit) do
    needle = String.downcase(word)

    elements
    |> Enum.flat_map(&[&1.key, &1.name])
    |> Enum.filter(&String.starts_with?(String.downcase(&1), needle))
    |> completion(limit)
  end

  @doc false
  # The completion of the matching references, in any order: each once,
  # without control characters, sorted by bytes; with their common prefix.
  @spec completion([String.t()], non_neg_integer()) :: %{
          items: [String.t()],
          total: non_neg_integer(),
          common: String.t()
        }
  def completion(references, limit) do
    all =
      references
      |> Enum.reject(&String.match?(&1, ~r/[\x00-\x1f\x7f]/))
      |> Enum.sort()
      |> Enum.dedup()

    %{items: Enum.take(all, limit), total: length(all), common: common_prefix(all)}
  end

  # The sorted list's first and last share the prefix that all share; it
  # ends at a whole character.
  defp common_prefix([]), do: ""

  defp common_prefix([first | _] = all) do
    last = List.last(all)
    n = :binary.longest_common_prefix([first, last])
    whole_characters(binary_part(first, 0, n))
  end

  defp whole_characters(prefix) do
    if String.valid?(prefix),
      do: prefix,
      else: whole_characters(binary_part(prefix, 0, byte_size(prefix) - 1))
  end

  @doc "Resolves a reference to one element."
  @spec resolve([Element.t()], String.t()) :: {:ok, Element.t()} | {:error, ref_error()}
  def resolve(elements, ref) do
    matchers = [
      &(&1.id == ref),
      &(byte_size(ref) >= 8 and String.starts_with?(&1.id, ref)),
      &(&1.type <> ":" <> &1.key == ref),
      &(&1.type <> ":" <> &1.name == ref),
      &(&1.key == ref),
      &(&1.name == ref)
    ]

    Enum.find_value(matchers, {:error, {:not_found, ref}}, fn match? ->
      case elements |> Enum.filter(match?) |> sort() do
        [] -> nil
        [one] -> {:ok, one}
        many -> {:error, {:ambiguous, ref, Enum.take(many, @max_candidates)}}
      end
    end)
  end

  @doc """
  One element with its chain of parents (the outermost first) and the
  number of its outgoing and incoming links by type.
  """
  @spec show([Element.t()], [Link.t()], String.t()) :: {:ok, detail()} | {:error, ref_error()}
  def show(elements, links, ref) do
    with {:ok, element} <- resolve(elements, ref) do
      by_id = Map.new(elements, &{&1.id, &1})

      {:ok,
       %{
         element: element,
         ancestors: ancestors(element, by_id, []),
         links_out:
           links |> Enum.filter(&(&1.from == element.id)) |> Enum.frequencies_by(& &1.type),
         links_in: links |> Enum.filter(&(&1.to == element.id)) |> Enum.frequencies_by(& &1.type)
       }}
    end
  end

  defp ancestors(%{parent: nil}, _by_id, acc), do: acc

  defp ancestors(%{parent: parent}, by_id, acc) do
    case by_id[parent] do
      nil -> acc
      p -> ancestors(p, by_id, [p | acc])
    end
  end

  @doc """
  The elements reached from one element over its links, breadth first, up
  to `depth` steps: `direction` `:out` follows links from it, `:in` to it,
  `:both` either way. `types` keeps only links of these types (all if
  empty). Each element is reached once, at its smallest depth; per depth,
  hops are sorted by direction, link type, key and id.
  """
  @spec links([Element.t()], [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(hop())} | {:error, ref_error()}
  def links(elements, links, ref, opts) do
    with {:ok, start} <- resolve(elements, ref) do
      by_id = Map.new(elements, &{&1.id, &1})
      {links, _reaches} = Dispatched.split(links)
      links = Enum.filter(links, &(opts[:types] in [nil, []] or &1.type in opts[:types]))
      directions = directions(Keyword.get(opts, :direction, :out))
      out = Enum.group_by(links, & &1.from)
      inc = Enum.group_by(links, & &1.to)
      index = %{out: out, in: inc}

      hops =
        walk(
          [start],
          1,
          Keyword.get(opts, :depth, 1),
          directions,
          index,
          by_id,
          %{start.id => true},
          []
        )

      {:ok, start, page(hops, Keyword.get(opts, :limit, 50))}
    end
  end

  defp directions(:both), do: [:in, :out]
  defp directions(direction), do: [direction]

  defp walk([], _depth, _max, _dirs, _index, _by_id, _seen, acc), do: acc
  defp walk(_frontier, depth, max, _dirs, _index, _by_id, _seen, acc) when depth > max, do: acc

  defp walk(frontier, depth, max, dirs, index, by_id, seen, acc) do
    candidates =
      for via <- frontier,
          dir <- dirs,
          link <- Map.get(index[dir], via.id, []),
          other = by_id[if(dir == :out, do: link.to, else: link.from)],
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
    walk(Enum.map(hops, & &1.element), depth + 1, max, dirs, index, by_id, seen, acc ++ hops)
  end

  @typedoc """
  One step of `chain/4`: how deep, the link followed (a `calls` link or a
  realization link), the element it came from and the element reached;
  `seen` if the element was already expanded earlier in the chain (it is
  then not expanded again), `ends` for a contract that ends the chain
  (stored `data` and `configuration`), `dispatch` for a method that a
  `calls` link with `dispatch: true` may reach instead of the method it
  leads to (`link` is then that `calls` link).
  """
  @type step :: %{
          depth: pos_integer(),
          link: Link.t(),
          via: Element.t(),
          element: Element.t(),
          seen: boolean(),
          ends: boolean(),
          dispatch: boolean()
        }

  @doc """
  The chain of interactions from one element, as the specification's
  "Following a chain" describes it, depth first: from code, its `calls`,
  each followed, if the call is marked
  `dispatch: true`, by the methods that override or implement the called
  one, directly or further down (following `overrides` and `implements`
  links backwards, by key), and
  the contracts it realizes with role `out`, all in the order of the
  code (see `SdmapCore.Query.chain/4`); from a contract, the code that
  realizes a contract with the same contract id with role `in`, in this
  map (by link type and key), and from an interaction then the classes
  and data types it `carries` (by key). A `data` or `configuration` contract ends
  the chain. Each element is expanded once; a later step to it is marked
  `seen`. Steps deeper than `depth` (default 8) are left out.
  """
  @spec chain([Element.t()], [Link.t()], String.t(), keyword()) ::
          {:ok, Element.t(), page(step())} | {:error, ref_error()}
  def chain(elements, links, ref, opts) do
    with {:ok, start} <- resolve(elements, ref) do
      graph = chain_graph(elements, links)
      max = Keyword.get(opts, :depth, 8)
      home = Reach.home(start, graph.homes)

      steps =
        case Keyword.get(opts, :abstract) do
          nil ->
            Chain.steps(
              start,
              home,
              %{
                out: fn element, home ->
                  element
                  |> next(home, graph)
                  |> Aspects.out_of(element, aspect_access(graph), &scoped(&1, graph))
                end,
                behind: &behind(&1, &2, &3, &4, graph),
                ends?: &Reach.ends?(&1, reach(graph))
              },
              max
            )

          owner ->
            access = %{
              next: fn element, home ->
                reads = for step <- reads(element, home, graph), do: [step]
                steps(element, home, graph, reads)
              end,
              home: home,
              behind: &Reach.behind(&1, &2, fn id -> graph.by_id[id] end, graph.homes),
              element: &graph.by_id[&1],
              owner: owner,
              label: Keyword.get(opts, :label, & &1.name),
              ends?: &Reach.ends?(&1, reach(graph))
            }

            Abstract.chain(start, access, max)
        end

      {:ok, start, page(steps, Keyword.get(opts, :limit, 50))}
    end
  end

  defp chain_graph(elements, links) do
    objects = Dispatched.objects(links)
    {links, reaches} = Dispatched.split(links)
    by_id = Map.new(elements, &{&1.id, &1})
    present = Enum.filter(links, &(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))
    role = fn l -> @entry_links |> Map.get(l.type, {nil, nil}) |> elem(1) end

    contracts =
      Enum.group_by(
        for(e <- elements, SdmapSpec.Contract.concept(e.type) != nil, do: e),
        &contract_id/1
      )

    %{
      by_id: by_id,
      calls:
        present
        |> Enum.filter(&(&1.type == "calls"))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &call_rank(&1, by_id))} end),
      out:
        present
        |> Enum.filter(&(role.(&1) == :out))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {from, ls} ->
          {from, Enum.sort_by(ls, &{&1.type, by_id[&1.to].key, &1.to})}
        end),
      in: present |> Enum.filter(&(role.(&1) == :in)) |> Enum.group_by(& &1.to),
      carries:
        present
        |> Enum.filter(&(&1.type == "carries"))
        |> Enum.group_by(& &1.from)
        |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, &{by_id[&1.to].key, &1.to})} end),
      reads:
        present
        |> Enum.filter(&(&1.type == "reads"))
        |> Enum.group_by(& &1.from, &{&1, by_id[&1.to], false})
        |> Map.new(fn {from, ls} ->
          {from, Enum.sort_by(ls, fn {_, t, _} -> {t.key, t.id} end)}
        end),
      overriders:
        present
        |> Enum.filter(&(&1.type in ["overrides", "implements"]))
        |> Enum.group_by(& &1.to, & &1.from),
      reaches: reaches,
      objects: objects,
      contracts: contracts,
      homes: Reach.homes(present, &by_id[&1]),
      intercepts: present |> Enum.filter(&(&1.type == "intercepts")) |> Enum.group_by(& &1.to),
      mapped_by:
        present |> Enum.filter(&(&1.type == "maps")) |> Enum.group_by(& &1.to, & &1.from),
      represented_by:
        present
        |> Enum.filter(&(&1.type == "represents"))
        |> Enum.group_by(& &1.to, & &1.from),
      matched:
        present
        |> Enum.filter(&(&1.type == "matches"))
        |> Enum.flat_map(&[{&1.from, &1.to}, {&1.to, &1.from}])
        |> Enum.group_by(&elem(&1, 0), &by_id[elem(&1, 1)])
    }
  end

  # The steps from an element with the code that intercepts them (rule 7)
  # and the callbacks of their data (rule 8), in the order of its code,
  # together with `reads`: for each read its step with what belongs to it.
  defp steps(element, home, graph, reads) do
    element
    |> next(home, graph)
    |> Aspects.woven(element, aspect_access(graph), &scoped(&1, graph), reads)
  end

  # The steps of code along `reads` and `writes` links with `entities`.
  defp scoped(id, graph) do
    for l <- Map.get(graph.out, id, []),
        Map.has_key?(l.attributes, "entities"),
        do: {l, graph.by_id[l.to], false}
  end

  # How `SdmapCore.Query.Aspects` reads the graph.
  defp aspect_access(graph) do
    %{
      element: &graph.by_id[&1],
      intercepts_to: &Map.get(graph.intercepts, &1, []),
      represented_by: &Map.get(graph.represented_by, &1, []),
      mapped_by: &Map.get(graph.mapped_by, &1, []),
      object: &graph.objects[{&1, &2}]
    }
  end

  # How `SdmapReach` reads the graph.
  defp reach(graph) do
    %{
      same: &Map.get(graph.contracts, &1, []),
      matched: &Map.get(graph.matched, &1.id, [])
    }
  end

  defp contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

  defp call_rank(link, by_id) do
    case Map.get(link.attributes, "order") do
      n when is_integer(n) -> {0, n, "", link.to}
      _ -> {1, 0, by_id[link.to].key, link.to}
    end
  end

  # The steps of code along its reads links that a chain in the
  # application `home` follows (rule 9).
  defp reads(method, home, graph),
    do: graph.reads |> Map.get(method.id, []) |> Reach.own(home, fn {l, t, _} -> {l, t} end)

  # Where a chain is at what a step leads to, as in `SdmapCore.Query`.
  defp behind(element, link, target, home, graph) do
    cond do
      SdmapSpec.Contract.concept(element.type) != nil ->
        Reach.behind(link, home, &graph.by_id[&1], graph.homes)

      SdmapSpec.Contract.concept(target.type) != nil ->
        Reach.application(home)

      true ->
        home
    end
  end

  # What a step leads to from an element, each with whether it is reached
  # by dispatch: for code, its calls (each followed by the methods it may be
  # dispatched to) and the contracts it uses; for a contract, the code that
  # offers a contract of the same id, and for an interaction then the
  # information it carries.
  defp next(element, home, graph) do
    if SdmapSpec.Contract.concept(element.type) == nil do
      (Map.get(graph.calls, element.id, []) ++ Map.get(graph.out, element.id, []))
      |> Reach.own(home, &{&1, graph.by_id[&1.to]})
      |> Enum.flat_map(&(&1 |> followed(graph) |> Reach.serving(home)))
    else
      {_ends, contracts} = Reach.from(element, reach(graph))

      for c <- contracts,
          l <- Map.get(graph.in, c.id, []),
          m = graph.by_id[l.from],
          SdmapSpec.Contract.concept(m.type) == nil do
        {l, m, false}
      end
      |> Enum.uniq_by(fn {l, m, _} -> {l.type, m.id} end)
      |> Enum.sort_by(fn {l, m, _} -> {l.type, m.key, m.id} end)
      |> Kernel.++(carried(element, graph))
    end
  end

  # The `carries` links of an interaction to the information it takes in
  # or gives out, by the key of the class or data type, then its id.
  defp carried(%Element{type: "interaction"} = element, graph),
    do: for(l <- Map.get(graph.carries, element.id, []), do: {l, graph.by_id[l.to], false})

  defp carried(_element, _graph), do: []

  # Where a link leads: to its element, and for a call marked
  # `dispatch: true` to the methods it may reach instead, as in
  # `SdmapCore.Query`: those overriding it, directly or further down, and
  # of those with code only the ones its places reach, where the links
  # say so (see `SdmapCore.Query.Dispatched`).
  defp followed(%Link{type: "calls", attributes: %{"dispatch" => true}} = link, graph) do
    code? = &match?(%{attributes: %{"control_flow" => %{}}}, graph.by_id[&1])

    below =
      link.to
      |> overriders(graph.overriders, MapSet.new([link.to]))
      |> MapSet.delete(link.to)
      |> MapSet.to_list()

    link
    |> SdmapReach.Dispatch.followed(graph.reaches[{link.from, link.to}], below, code?)
    |> Enum.flat_map(&List.wrap(graph.by_id[&1]))
    |> Enum.sort_by(&{&1.id != link.to, &1.key, &1.id})
    |> Enum.map(&{link, &1, &1.id != link.to})
  end

  defp followed(link, graph), do: [{link, graph.by_id[link.to], false}]

  defp overriders(id, by_target, seen) do
    by_target
    |> Map.get(id, [])
    |> Enum.reduce(seen, fn from, seen ->
      if MapSet.member?(seen, from),
        do: seen,
        else: overriders(from, by_target, MapSet.put(seen, from))
    end)
  end

  @doc """
  All contracts of the system that behaviour runs through, each with the
  methods that realize it (see `SdmapCore.Query.entries/5`), sorted by type,
  key and id.
  """
  @spec entries([Element.t()], [Link.t()]) :: [%{element: Element.t(), methods: [Element.t()]}]
  def entries(elements, links) do
    by_id = Map.new(elements, &{&1.id, &1})

    methods =
      for l <- links,
          Map.has_key?(@entry_links, l.type),
          {contract, method} = {l.to, l.from},
          by_id[method] != nil,
          reduce: %{} do
        acc -> Map.update(acc, contract, [by_id[method]], &[by_id[method] | &1])
      end

    elements
    |> Enum.filter(&(&1.type in @entry_types))
    |> Enum.sort_by(&{&1.type, &1.key, &1.id})
    |> Enum.map(&%{element: &1, methods: methods |> Map.get(&1.id, []) |> sort() |> Enum.uniq()})
  end

  defp of_types(elements, []), do: elements
  defp of_types(elements, types), do: Enum.filter(elements, &(&1.type in types))

  defp sort(elements), do: Enum.sort_by(elements, &{&1.key, &1.id})

  defp page(items, limit), do: %{items: Enum.take(items, limit), total: length(items)}
end
