# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Query.Index do
  @moduledoc """
  The elements and links of a map, indexed for `SdmapCore.Query`, so that a
  question costs about as much as its answer and not as much as the map.

  The rows live in a protected ETS table owned by the process that built
  the index; lookups from other processes copy only the rows they read, so
  many questions can be answered at once. Or they live in files
  (`SdmapCore.Query.Index.Files`, see `open/2`), which `sdmap build` writes
  once so that a question without a map server reads only its rows. The
  rows are only ever read by key, never listed, so their internal order
  cannot reach a result. Lists in
  rows are in a fixed order (see `t:t/0`), so the same elements and links
  give the same answers, in whatever order they come.
  """

  alias SdmapCore.Query.{Aspects, Dispatched}
  alias SdmapCore.Query.Index.Files
  alias SdmapSdk.Aspect.Index, as: Resolver
  alias SdmapSdk.{Element, Link}

  @enforce_keys [:table, :ids, :search]
  defstruct @enforce_keys ++ [cache: nil, brief: false]

  @typedoc """
    * `table`: the ETS table with the rows:
      * `{{:e, id}, element}`, and for one with a control flow
        `{{:brief, id}, element}` with an empty one (see `brief/1`),
      * `{{:out, id}, links}` and `{{:in, id}, links}`: links from and to
        the element, sorted by `from`, `type` and `to`,
      * `{{:ref, kind, value}, ids}` for `kind` `:type_key` (`TYPE:KEY`),
        `:key` and `:name`, ids sorted by key and id,
      * `{{:calls, id}, links}`: `calls` links from the element, in the
        order `SdmapCore.Query.chain/4` follows them,
      * `{{:uses, id}, links}`: realization links with role `out` from the
        element, by type, key of the contract and its id,
      * `{{:steps, id}, links}`: the links along which
        `SdmapCore.Query.impact/4` goes on from code, in the order of the
        code (see `steps/2`), and `{{:going_on, id}, place}`: where among
        them code goes on to what it intercepts (see `going_on/2`),
      * `{{:offered, id}, links}`: realization links with role `in` to the
        contract, sorted as `out`,
      * `{{:overriders, id}, ids}`: the methods with an `overrides` or
        `implements` link to the method,
      * `{{:reaches, from, to}, ids}`: the methods that the dispatched
        call of `to` in the method `from` may reach, where that is known
        (see `SdmapCore.Query.Dispatched`), and `{{:reaching, id}, ids}`:
        the methods with such a call that may reach the method,
      * `{{:certain, from, to}, ids}`: the methods that such a call
        reaches for sure, where the method is entered on several beans,
      * `{{:object, from, to}, object}`: the object that a call is made on,
        where it decides whether the call passes a proxy (see
        `SdmapReach.Passing`),
      * `{{:contract, contract_id}, ids}`: contracts of the contract id,
        sorted by id,
      * `{:homes, sources}`: the applications that share code (see
        `homes/1`),
      * `{{:places, id}, ids}`: where the code `id` intercepts (see
        `places/2`),
      * `{{:intercepted, id}, links}`: the `intercepts` links to the
        element, sorted as `in`, and `{{:represented, id}, ids}`: the
        `from` of its `represents` links, in that order; only these of all
        links to an element are what `aspect_access/1` reads,
      * `{:intercepts, boolean}`: whether the map has `intercepts` links,
      * `{:containers, containers}`: what the generic types hold that the
        attributes `containers` name (see `containers/1`),
      * `{:entries, entries}`: every entry of `SdmapCore.Query.entries/5`
        as `{id, method ids, type, technology, exported}`, sorted, so that
        entries can be chosen without reading their elements, and
        `{{:exposed, id}, true}` for each that it lists by default;
    * `ids`: all ids, sorted, for prefix lookups;
    * `search`: the lowercase keys and names of all elements in one binary,
      the offset where each element's part starts, and for each element
      `{id, key, type, lowercase key, lowercase name}`, all sorted by
      key and id, for `find`.

  In an index in files, all three are the open `SdmapCore.Query.Index.Files`;
  `cache` is then an ETS table that keeps the rows read (see `cached/2`),
  or nil. `brief`: whether `element/2` gives the brief rows (see `brief/1`).
  """
  @type t :: %__MODULE__{
          table: :ets.tid() | Files.t(),
          ids: tuple() | Files.t(),
          search: {binary(), tuple(), tuple()} | Files.t(),
          cache: :ets.tid() | nil,
          brief: boolean()
        }

  @realization SdmapSpec.Contract.realization_links()
  @entry_types ~w(operation channel trigger)

  # Separates the texts in the search binary; a term that contains it
  # matches nothing, since no key or name holds it.
  @separator <<0>>

  @doc """
  Indexes elements and links. Links to or from an element that is not
  among `elements` are left out. `extra` are more rows, as for `write/4`.
  """
  @spec new([Element.t()], [Link.t()], [{term(), term()}]) :: t()
  def new(elements, links, extra \\ []) do
    {rows, ids, search} = rows(elements, links, extra)
    table = :ets.new(__MODULE__, [:set, :protected, read_concurrency: true])
    :ets.insert(table, extra ++ rows)
    %__MODULE__{table: table, ids: ids, search: search}
  end

  @doc """
  Writes the index of `elements` and `links` into the folder `dir` (see
  `SdmapCore.Query.Index.Files`); `extra` are more rows, such as the
  shadows of a view (`{{:shadow, id}, id}`).
  """
  @spec write(Path.t(), [Element.t()], [Link.t()], [{term(), term()}]) ::
          :ok | {:error, File.posix()}
  def write(dir, elements, links, extra \\ []) do
    {rows, ids, search} = rows(elements, links, extra)
    Files.write(dir, extra ++ rows, ids, search)
  end

  @doc """
  Opens the index that `write/4` wrote into `dir`; `sizes` are the sizes
  its files must have, by file name. Read the index like one in memory and
  `delete/1` it when done, which closes its files. Option `memory`: see
  `SdmapCore.Query.Index.Files.open/3`.
  """
  @spec open(Path.t(), %{String.t() => non_neg_integer()}, keyword()) ::
          {:ok, t()} | {:error, String.t()}
  def open(dir, sizes, opts \\ []) do
    with {:ok, files} <- Files.open(dir, sizes, opts),
         do: {:ok, %__MODULE__{table: files, ids: files, search: files}}
  end

  @doc "The element a view shows in place of the element `id` (see `write/4`), or `id`."
  @spec shadow(t(), String.t()) :: String.t()
  def shadow(index, id), do: lookup(index, {:shadow, id}, id)

  # The rows, the sorted ids and the search of an index.
  defp rows(elements, links, extra) do
    elements = sorted(elements, & &1.id)
    certain = Dispatched.certain(links)
    objects = Dispatched.objects(links)
    {links, reaches} = Dispatched.split(links)
    links = sorted(links, &{&1.from, &1.type, &1.to})
    by_id = Map.new(elements, &{&1.id, &1})
    known = Enum.filter(links, &(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))
    entries = entries(elements, known, by_id)

    rows = [
      for(e <- elements, do: {{:e, e.id}, e}),
      for(%Element{attributes: %{"control_flow" => %{}} = a} = e <- elements) do
        {{:brief, e.id}, %{e | attributes: %{a | "control_flow" => %{}}}}
      end,
      groups(:out, Enum.group_by(known, & &1.from)),
      groups(:in, Enum.group_by(known, & &1.to)),
      refs(elements),
      chain(elements, known, by_id),
      reach_rows(reaches, certain, for({{:shadow, id}, s} <- extra, into: %{}, do: {id, s})),
      for({{from, to}, object} <- objects, do: {{:object, from, to}, object}),
      {:containers, SdmapSdk.Containers.all(elements)},
      {:homes, SdmapReach.homes(known, &by_id[&1])},
      {:entries, entries},
      for(
        {id, _, _, _, _} <- SdmapSpec.Contract.exposed(entries, &elem(&1, 3)),
        do: {{:exposed, id}, true}
      ),
      place_rows(known, by_id),
      aspect_rows(known),
      {:entry_links, Enum.filter(known, &(&1.type in ["exposes", "listens", "handles"]))}
    ]

    {List.flatten(rows), elements |> Enum.map(& &1.id) |> List.to_tuple(),
     elements |> Enum.sort_by(&{&1.key, &1.id}) |> search()}
  end

  # What the dispatched calls reach, as the index shows the methods (the
  # element that shadows each), and the other way round.
  defp reach_rows(reaches, certain, shadows) do
    shown = fn ids -> ids |> Enum.map(&Map.get(shadows, &1, &1)) |> Enum.uniq() |> Enum.sort() end
    forward = for {{from, to}, ids} <- reaches, do: {{from, to}, shown.(ids)}

    backward =
      for({{from, _to}, ids} <- forward, id <- ids, do: {id, from})
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    [
      for({{from, to}, ids} <- forward, do: {{:reaches, from, to}, ids}),
      for({{from, to}, ids} <- certain, do: {{:certain, from, to}, shown.(ids)}),
      for({id, froms} <- backward, do: {{:reaching, id}, froms |> Enum.uniq() |> Enum.sort()})
    ]
  end

  # The list itself if it is already sorted by `key`, as a map's elements
  # and links are; sorted otherwise.
  defp sorted(list, key) do
    keys = Enum.map(list, key)
    if keys == Enum.sort(keys), do: list, else: Enum.sort_by(list, key)
  end

  defp chain(elements, known, by_id) do
    key = fn id -> by_id[id].key end
    calls = from(known, &(&1.type == "calls"), &call_rank(&1, key))
    uses = from(known, &(role(&1) == :out), &{&1.type, key.(&1.to), &1.to})
    reads = from(known, &(&1.type == "reads"), &{key.(&1.to), &1.to})

    [
      groups(:calls, calls),
      groups(:uses, uses),
      steps(elements, calls, uses, reads, key),
      groups(
        :offered,
        known |> Enum.filter(&(role(&1) == :in)) |> Enum.group_by(& &1.to)
      ),
      groups(
        :overriders,
        known
        |> Enum.filter(&(&1.type in ["overrides", "implements"]))
        |> Enum.group_by(& &1.to, & &1.from)
      ),
      groups(
        :contract,
        for(e <- elements, SdmapSpec.Contract.concept(e.type) != nil, do: e)
        |> Enum.group_by(&contract_id/1, & &1.id)
      )
    ]
  end

  # The links that `keep?` keeps, by the element they come from, sorted.
  defp from(links, keep?, rank) do
    links
    |> Enum.filter(keep?)
    |> Enum.group_by(& &1.from)
    |> Map.new(fn {from, ls} -> {from, Enum.sort_by(ls, rank)} end)
  end

  # The rows of `steps/2` and `going_on/2`.
  defp steps(elements, calls, uses, reads, key) do
    for e <- elements,
        SdmapSpec.Contract.concept(e.type) == nil,
        [own, used, read] = Enum.map([calls, uses, reads], &Map.get(&1, e.id, [])),
        links = Enum.reject(own ++ used, &Map.has_key?(&1.attributes, "entities")) ++ read,
        links != [] or Aspects.goes_on?(e),
        {links, going_on} = Aspects.in_order(links, e, key),
        {kind, value} <- [steps: links, going_on: going_on],
        value not in [[], nil],
        do: {{kind, e.id}, value}
  end

  defp groups(kind, groups), do: for({id, list} <- groups, do: {{kind, id}, list})

  # Where the code of each `intercepts` link runs, as
  # `SdmapSdk.Aspect.Index.places/2` resolves it: by the id it runs from.
  defp place_rows(known, by_id) do
    intercepts = Enum.filter(known, &(&1.type == "intercepts"))

    if intercepts == [] do
      []
    else
      aspects = Resolver.new(by_id, known)

      intercepts
      |> Enum.group_by(& &1.from)
      |> Enum.map(fn {from, ls} ->
        {{:places, from},
         ls
         |> Enum.flat_map(&Resolver.places(aspects, &1))
         |> Enum.uniq()
         |> Enum.sort()}
      end)
    end
  end

  defp aspect_rows(known) do
    intercepts = Enum.filter(known, &(&1.type == "intercepts"))

    [
      {:intercepts, intercepts != []},
      groups(:intercepted, Enum.group_by(intercepts, & &1.to)),
      groups(
        :represented,
        known |> Enum.filter(&(&1.type == "represents")) |> Enum.group_by(& &1.to, & &1.from)
      )
    ]
  end

  defp refs(elements) do
    rows =
      elements
      |> Enum.flat_map(fn e ->
        [{{:type_key, e.type <> ":" <> e.key}, e}, {{:key, e.key}, e}, {{:name, e.name}, e}]
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for {{kind, value}, es} <- rows do
      {{:ref, kind, value}, es |> Enum.sort_by(&{&1.key, &1.id}) |> Enum.map(& &1.id)}
    end
  end

  defp role(link), do: @realization |> Map.get(link.type, {nil, nil}) |> elem(1)

  defp call_rank(link, key) do
    case Map.get(link.attributes, "order") do
      n when is_integer(n) -> {0, n, "", link.to}
      _ -> {1, 0, key.(link.to), link.to}
    end
  end

  @doc "The contract id of a contract element (its id if it has none)."
  @spec contract_id(Element.t()) :: String.t()
  def contract_id(element), do: get_in(element.attributes, ["contract", "id"]) || element.id

  # Entries with the ids of their methods (sorted by key and id, unique).
  defp entries(elements, links, by_id) do
    methods =
      for l <- links, Map.has_key?(@realization, l.type), reduce: %{} do
        acc -> Map.update(acc, l.to, [l.from], &[l.from | &1])
      end

    elements
    |> Enum.filter(&(&1.type in @entry_types))
    |> Enum.sort_by(&{&1.type, &1.key, &1.id})
    |> Enum.map(fn e ->
      ids =
        methods
        |> Map.get(e.id, [])
        |> Enum.uniq()
        |> Enum.sort_by(&{by_id[&1].key, &1})

      {e.id, ids, e.type, get_in(e.attributes, ["contract", "technology"]),
       get_in(e.attributes, ["java", "exported"]) == true}
    end)
  end

  defp search(elements) do
    {parts, starts, infos, _offset} =
      Enum.reduce(elements, {[], [], [], 0}, fn e, {parts, starts, infos, offset} ->
        key = String.downcase(e.key)
        name = String.downcase(e.name)
        part = [key, @separator, name, @separator]
        info = {e.id, e.key, e.type, key, name}
        {[part | parts], [offset | starts], [info | infos], offset + IO.iodata_length(part)}
      end)

    {parts |> Enum.reverse() |> IO.iodata_to_binary(),
     starts |> Enum.reverse() |> List.to_tuple(), infos |> Enum.reverse() |> List.to_tuple()}
  end

  @doc "Removes the index's table. The index cannot be used afterwards."
  @spec delete(t()) :: :ok

  def delete(%__MODULE__{table: %Files{} = files}), do: Files.close(files)

  def delete(%__MODULE__{table: table}) do
    :ets.delete(table)
    :ok
  end

  @doc """
  Runs `fun` with the index and returns its result. An index in files
  then keeps each row it reads in an ETS table of the calling process, so
  that a question that reads the same rows again and again (such as
  `SdmapCore.Query.impact/4`) reads each only once; the table is deleted
  afterwards. The rows are the same, so are the answers.
  """
  @spec cached(t(), (t() -> result)) :: result when result: term()
  def cached(%__MODULE__{table: %Files{}, cache: nil} = index, fun) do
    cache = :ets.new(__MODULE__, [:set, :private])

    try do
      fun.(%{index | cache: cache})
    after
      :ets.delete(cache)
    end
  end

  def cached(index, fun), do: fun.(index)

  @doc """
  `fun.()`, kept under `key` while the index is `cached/2`, so that a
  question computes it once. `fun` must depend only on the index and
  `key`.
  """
  @spec memo(t(), term(), (-> value)) :: value when value: term()
  def memo(%__MODULE__{cache: nil}, _key, fun), do: fun.()

  def memo(%__MODULE__{cache: cache}, key, fun) do
    case :ets.lookup(cache, {:memo, key}) do
      [{_, value}] ->
        value

      [] ->
        value = fun.()
        :ets.insert(cache, {{:memo, key}, value})
        value
    end
  end

  @doc """
  Whether the map has `intercepts` links; `true` if the index does not
  say, so that nothing is left out.
  """
  @spec intercepts?(t()) :: boolean()
  def intercepts?(index), do: lookup(index, :intercepts, true) != false

  @doc "What the generic types of the map hold (`SdmapSdk.Containers.all/1`)."
  @spec containers(t()) :: SdmapSdk.Containers.t()
  def containers(index), do: lookup(index, :containers, %{})

  @doc "The sources of the applications that share code (`SdmapReach.homes/2`)."
  @spec homes(t()) :: [String.t()]
  def homes(index), do: lookup(index, :homes, [])

  @doc """
  The index with elements whose control flow is empty (`%{}`, where they
  have one). The control flows are most of a map, so a search that visits
  much of it reads and keeps only a fraction this way.
  """
  @spec brief(t()) :: t()
  def brief(index), do: %{index | brief: true}

  @doc "The element with this id, or `nil`; see `brief/1`."
  @spec element(t(), String.t()) :: Element.t() | nil
  def element(%__MODULE__{brief: true} = index, id),
    do: lookup(index, {:brief, id}, nil) || lookup(index, {:e, id}, nil)

  def element(index, id), do: lookup(index, {:e, id}, nil)

  @doc "The elements with these ids, in their order; unknown ids are left out."
  @spec elements(t(), [String.t()]) :: [Element.t()]
  def elements(index, ids) do
    for id <- ids, e = element(index, id), e != nil, do: e
  end

  @doc "All elements, sorted by id."
  @spec all(t()) :: [Element.t()]
  def all(index), do: elements(index, all_ids(index))

  @doc "All links, sorted by `from`, `type` and `to`."
  @spec all_links(t()) :: [Link.t()]
  def all_links(index) do
    for id <- all_ids(index), l <- links(index, :out, id), do: l
  end

  defp all_ids(%__MODULE__{ids: %Files{} = files}), do: Files.ids(files)
  defp all_ids(%__MODULE__{ids: ids}), do: Tuple.to_list(ids)

  @doc """
  The links of a kind of row (`:out`, `:in`, `:calls`, `:uses`,
  `:offered`) for an element, in the row's order.
  """
  @spec links(t(), :out | :in | :calls | :uses | :offered, String.t()) :: [Link.t()]
  def links(index, kind, id), do: lookup(index, {kind, id}, [])

  @doc """
  The links along which a question goes on from the code `id`, in the
  order of its code (`SdmapCore.Query.Flow.in_order/3`): its `calls`, its
  realization links with role `out` without those for some `entities`
  alone, and its `reads`.
  """
  @spec steps(t(), String.t()) :: [Link.t()]
  def steps(index, id), do: lookup(index, {:steps, id}, [])

  @doc """
  Where among its `steps/2` the code `id` goes on to what it intercepts
  (`SdmapCore.Query.Aspects.in_order/3`), or `nil` if it does not.
  """
  @spec going_on(t(), String.t()) :: Aspects.going_on() | nil
  def going_on(index, id), do: lookup(index, {:going_on, id}, nil)

  @doc "Whether `SdmapCore.Query.entries/5` lists the element `id` by default."
  @spec exposed?(t(), String.t()) :: boolean()
  def exposed?(index, id), do: lookup(index, {:exposed, id}, false)

  @doc """
  The ids of the methods, contracts and classes (for callbacks) where the
  code `id` intercepts (the `from` of `intercepts` links), sorted: the places that
  `SdmapSdk.Aspect.Index.places/2` gives for its links.
  """
  @spec places(t(), String.t()) :: [String.t()]
  def places(index, id), do: lookup(index, {:places, id}, [])

  @doc """
  How `SdmapSdk.Aspect.Index.resolve/2` reads the index: what intercepts a
  method or a contract, by the same rules as in memory.
  """
  @spec aspect_access(t()) :: Resolver.access()
  def aspect_access(index) do
    %{
      element: &element(index, &1),
      intercepts_to: &lookup(index, {:intercepted, &1}, []),
      represented_by: &lookup(index, {:represented, &1}, []),
      mapped_by: fn id -> for l <- links(index, :in, id), l.type == "maps", do: l.from end
    }
  end

  @doc """
  The ids of the methods that override or implement the method `id`
  directly (`overrides` and `implements` links to it), in no particular order.
  """
  @spec overriders(t(), String.t()) :: [String.t()]
  def overriders(index, id), do: lookup(index, {:overriders, id}, [])

  @doc """
  The ids of the methods that the dispatched call of the method `to` in
  the method `from` may reach, as the index shows them (see `shadow/2`),
  sorted; nil where that is not known and every method that overrides or
  implements `to` may be reached.
  """
  @spec reaches(t(), String.t(), String.t()) :: [String.t()] | nil
  def reaches(index, from, to), do: lookup(index, {:reaches, from, to}, nil)

  @doc """
  The ids of the methods that the dispatched call of the method `to` in
  the method `from` reaches for sure, as the index shows them, sorted.
  """
  @spec certain(t(), String.t(), String.t()) :: [String.t()]
  def certain(index, from, to), do: lookup(index, {:certain, from, to}, [])

  @doc """
  The object that the call of the method `to` in the method `from` is
  made on, as `SdmapReach.Passing.find/1` has it, or nil.
  """
  @spec object(t(), String.t(), String.t()) :: SdmapReach.Passing.object() | nil
  def object(index, from, to), do: lookup(index, {:object, from, to}, nil)

  @doc """
  The ids of the methods with a dispatched call that `reaches/3` says may
  reach the method `id`, sorted.
  """
  @spec reaching(t(), String.t()) :: [String.t()]
  def reaching(index, id), do: lookup(index, {:reaching, id}, [])

  @doc """
  The elements a reference of a kind (`:type_key`, `:key`,
  `:name`) names, sorted by key and id.
  """
  @spec refs(t(), :type_key | :key | :name, String.t()) :: [Element.t()]
  def refs(index, kind, value), do: elements(index, lookup(index, {:ref, kind, value}, []))

  @doc "The contracts with this contract id, sorted by id."
  @spec contracts(t(), String.t()) :: [Element.t()]
  def contracts(index, contract_id),
    do: elements(index, lookup(index, {:contract, contract_id}, []))

  @doc """
  The entries (see `SdmapCore.Query.entries/5`), sorted by type, key and id,
  each with its methods.
  """
  @spec entries(t()) :: [%{element: Element.t(), methods: [Element.t()]}]
  def entries(index) do
    for head <- entry_heads(index), entry = entry(index, head), entry != nil, do: entry
  end

  @doc """
  The entries without their elements, in the order of `entries/1`: id,
  method ids, type, contract technology and whether the module exports
  the package (attribute `java.exported`). `entry/2` reads one.
  """
  @spec entry_heads(t()) :: [
          %{
            id: String.t(),
            methods: [String.t()],
            type: String.t(),
            technology: String.t() | nil,
            exported: boolean()
          }
        ]
  def entry_heads(index) do
    for {id, methods, type, technology, exported} <- lookup(index, :entries, []),
        do: %{id: id, methods: methods, type: type, technology: technology, exported: exported}
  end

  @doc "The entry of a head of `entry_heads/1`, with its element and methods, or `nil`."
  @spec entry(t(), map()) :: %{element: Element.t(), methods: [Element.t()]} | nil
  def entry(index, head) do
    case element(index, head.id) do
      nil -> nil
      e -> %{element: e, methods: elements(index, head.methods)}
    end
  end

  @doc """
  The `exposes`, `listens` and `handles` links, sorted by `from`, `type`
  and `to`: what a sequence diagram starts from.
  """
  @spec entry_links(t()) :: [Link.t()]
  def entry_links(index), do: lookup(index, :entry_links, [])

  defp lookup(%__MODULE__{table: %Files{} = files, cache: nil}, key, default),
    do: Files.lookup(files, key, default)

  defp lookup(%__MODULE__{table: %Files{} = files, cache: cache}, key, default) do
    case :ets.lookup(cache, key) do
      [{_, value}] ->
        value

      [] ->
        value = Files.lookup(files, key, default)
        :ets.insert(cache, {key, value})
        value
    end
  end

  defp lookup(%__MODULE__{table: table}, key, default) do
    case :ets.lookup(table, key) do
      [{_, value}] -> value
      [] -> default
    end
  end

  @doc """
  The elements whose lowercase key or name contains `needle`
  (already lowercase), of one of `types` (all if empty), as
  `{id, key, lowercase key, lowercase name}`, sorted by key and id.
  Elements are not read, so that a term that matches much of the map stays
  cheap.
  """
  @spec candidates(t(), String.t(), [String.t()]) ::
          [{String.t(), String.t(), String.t(), String.t()}]
  def candidates(%__MODULE__{search: %Files{} = files}, needle, types) do
    {blob, starts} = Files.search(files)
    candidates(blob, starts, {Files.info_count(files), &Files.info(files, &1)}, needle, types)
  end

  def candidates(%__MODULE__{search: {blob, starts, infos}}, needle, types) do
    # A short term matches nearly everywhere; testing each element in
    # memory is cheaper than listing every match.
    if byte_size(needle) in 1..2 and not String.contains?(needle, @separator) do
      for i <- scan(infos, :binary.compile_pattern(needle)),
          found = info(elem(infos, i), types),
          found != nil,
          do: found
    else
      candidates(blob, starts, {tuple_size(infos), &elem(infos, &1)}, needle, types)
    end
  end

  defp info({id, key, type, lk, ln}, types),
    do: if(types == [] or type in types, do: {id, key, lk, ln})

  defp scan(infos, pattern) do
    for i <- 0..(tuple_size(infos) - 1)//1,
        {_, _, _, lk, ln} = elem(infos, i),
        :binary.match(lk, pattern) != :nomatch or :binary.match(ln, pattern) != :nomatch,
        do: i
  end

  defp candidates(blob, starts, {count, info}, needle, types) do
    keep? = fn {_id, _key, type, _lk, _ln} -> types == [] or type in types end

    positions =
      cond do
        String.contains?(needle, @separator) ->
          []

        needle == "" ->
          Enum.to_list(0..(count - 1)//1)

        true ->
          blob
          |> :binary.matches(needle)
          |> Enum.map(fn {pos, _} -> owner(starts, pos, 0, tuple_size(starts) - 1) end)
          |> Enum.dedup()
      end

    for i <- positions,
        {id, key, _, lk, ln} = info = info.(i),
        keep?.(info),
        do: {id, key, lk, ln}
  end

  # The index of the last start at or before pos (binary search).
  defp owner(_starts, _pos, low, high) when low >= high, do: low

  defp owner(starts, pos, low, high) do
    mid = div(low + high + 1, 2)

    if elem(starts, mid) <= pos,
      do: owner(starts, pos, mid, high),
      else: owner(starts, pos, low, mid - 1)
  end

  @doc "The elements whose id starts with `prefix`, sorted by id."
  @spec with_id_prefix(t(), String.t()) :: [Element.t()]
  def with_id_prefix(%__MODULE__{ids: ids} = index, prefix) do
    {count, at} =
      case ids do
        %Files{} = files -> {Files.id_count(files), &Files.id_at(files, &1)}
        ids -> {tuple_size(ids), &elem(ids, &1)}
      end

    first = lower_bound(at, prefix, 0, count)

    matching =
      first
      |> Stream.iterate(&(&1 + 1))
      |> Stream.take_while(&(&1 < count and String.starts_with?(at.(&1), prefix)))
      |> Enum.map(at)

    elements(index, matching)
  end

  defp lower_bound(_at, _value, low, high) when low >= high, do: low

  defp lower_bound(at, value, low, high) do
    mid = div(low + high, 2)

    if at.(mid) < value,
      do: lower_bound(at, value, mid + 1, high),
      else: lower_bound(at, value, low, mid)
  end
end
