# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapWebmap.Uml do
  @moduledoc """
  The files of the UML view: the map's nested UML diagrams, laid out by
  `SdmapUml.Layout`, split into one file per diagram so that the page loads
  only what is on screen.

    * `uml/map.js`: the map's name, sources, the root boxes and the text
      metrics of the layout
    * `uml/d/<box>.js`: the inner diagram of one box: its boxes (without
      their own inner diagrams), the edges between them, the details and
      links of the elements shown in it, and its Mermaid text
    * `uml/search.js`: the name, type, key and location of every element
      shown, loaded when the search or a link is first used; the parts of
      generated code (the nested classes and members of a class that a
      setup component of kind `descriptors` stands for) are `unlisted`:
      links lead to them, the search does not list them
    * `uml/f/<box>.js`: the activities of the behaviours of a bean and of
      the helpers they reach (see `SdmapWebmap.Activity`), loaded when the
      page draws one of them, with the data structures of the messages
      they name, laid out (see `structure_json/4`), if any
    * `uml/s/<key>.js`: a data structure, laid out: of a method that takes
      or gives classes of the map (`SdmapUml.Structure`), of a table's data
      model (`SdmapUml.DataModel`) or of what a contract carries, loaded
      when the page draws it

  The page shows the map's augmented view (see `SdmapUml.View`): all layers,
  and every element that represents code (such as a Spring bean) in place
  of the code it stands for. Whatever the configuration's views are, the
  page shows this one. An element that a representer stands for (such as
  the class of a bean and its methods) is located at its representer, so
  that the search and links lead there, and its links are those of the
  full map.

  Each file is a script that hands its data to a function of the page
  (`SDMAP_UML.map`, `SDMAP_UML.diagram`, `SDMAP_UML.search`, `SDMAP_UML.flows`), because pages
  opened from disk may load scripts but not fetch files. A box's file is
  named after a digest of the box's id, so names are stable and safe.

  Elements are referred to by their number: their position in the search
  index, which lists the shown elements by name and id. An element's
  location is the list of box files from a root down to the box that shows
  it, and whether it is a member line of that box (a field, method,
  column, key, endpoint or job) rather than the box itself.
  """

  alias SdmapReach.CallTargets
  alias SdmapSpec.CanonicalJson
  alias SdmapUml.Layout
  alias SdmapUml.Layout.{Box, Line, Path}
  alias SdmapWebmap.Activity

  # The steps of preparing the files, for the progress of the output;
  # making the files then reports one per file.
  @steps 7

  @doc "The files of the UML view, as `{path, iodata}` pairs."
  @spec files(SdmapSdk.Output.Input.t()) :: [{String.t(), iodata()}]
  def files(input) do
    {elements, links, shadows} =
      SdmapUml.View.project_with_shadows(input.elements, input.links, augmented(input))

    targets = input.call_targets || CallTargets.find(input.elements, input.links)

    view_files(%{input | elements: elements, links: links}, %{
      shadows: shadows,
      similar: similar(input.inferences),
      full: {input.elements, input.links, targets}
    })
  end

  # The augmented view: all layers, and all representing elements in
  # place of what they represent.
  defp augmented(input) do
    layers = input.elements |> Enum.flat_map(& &1.layers) |> Enum.uniq() |> Enum.sort()
    representing = for %{type: "represents", from: f} <- input.links, into: MapSet.new(), do: f

    abstractions =
      input.elements
      |> Enum.filter(&MapSet.member?(representing, &1.id))
      |> Enum.flat_map(& &1.layers)
      |> Enum.uniq()
      |> Enum.sort()

    %{name: "augmented", layers: layers, abstractions: abstractions}
  end

  # For each element that an inference of kind `similar` names: the other
  # element, the value and the field pairs, this element's field first, as
  # [other id, value, [[field, other field, value], ...]], the highest value
  # first, then by inference id.
  defp similar(inferences) do
    for %{kind: "similar", elements: [a, b]} = i <- inferences,
        {id, other, mine, theirs} <- [{a, b, "first", "second"}, {b, a, "second", "first"}] do
      pairs =
        for f <- Map.get(i.attributes, "fields", []),
            do: [f[mine], f[theirs], f["value"]]

      {id, {-i.value, i.id}, [other, i.value, pairs]}
    end
    |> Enum.group_by(&elem(&1, 0), &Tuple.delete_at(&1, 0))
    |> Map.new(fn {id, list} -> {id, list |> Enum.sort() |> Enum.map(&elem(&1, 1))} end)
  end

  # For each kind of nodes and relationships of a graph: the relationships
  # it is part of, as [from, relationship, to], each an element number, or
  # the label of nodes that the map does not have.
  defp joins(elements, numbers) do
    number = fn
      nil -> nil
      {label, id} -> numbers[id] || label
    end

    for {r, from, to} <- SdmapUml.DataModel.ends(elements),
        numbers[r] != nil,
        id <- Enum.uniq([r | for({_, id} when id != nil <- [from, to], do: id)]) do
      {id, [number.(from), numbers[r], number.(to)]}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp view_files(input, others) do
    {full_elements, full_links, targets} = others.full
    step = &input.progress.(&1, @steps, "steps")
    step.(0)

    roots = SdmapUml.diagrams(input.elements, input.links, others.full)

    layout = Layout.layout(roots)
    mermaid = roots |> SdmapUml.mermaid() |> Map.new(&{&1.node, &1.text})
    step.(1)
    in_view = Map.new(input.elements, &{&1.id, &1})
    # Elements that a representer stands for (such as the class of a bean)
    # are not in the view, but in the full map.
    by_id = full_elements |> Map.new(&{&1.id, &1}) |> Map.merge(in_view)

    boxes = Enum.flat_map(layout.boxes, &walk(&1, []))
    hashes = hashes(boxes)
    locations = boxes |> locations(hashes) |> at_representers(others.shadows, by_id)

    numbers =
      by_id
      |> Map.values()
      |> Enum.filter(&Map.has_key?(locations, &1.id))
      |> Enum.sort_by(&{&1.name, &1.id})
      |> Enum.with_index()
      |> Map.new(fn {e, i} -> {e.id, i} end)

    step.(2)

    # Their links are those of the full map.
    shadowed = for {id, _} <- numbers, not Map.has_key?(in_view, id), into: MapSet.new(), do: id

    shadowed_links =
      for l <- full_links,
          MapSet.member?(shadowed, l.from) or MapSet.member?(shadowed, l.to),
          do: l

    beans = beans(full_links, numbers, by_id)
    builders = SdmapUml.Prepare.builders(full_elements)
    resolve = SdmapUml.Structure.resolver(full_elements, full_links)
    data_models = SdmapUml.DataModel.index(full_elements, full_links)
    structure_env = {resolve, data_models, by_id}
    structures = structures(numbers, boxes, structure_env)
    used_in = used_in(numbers, by_id, resolve, structures)
    requests = SdmapUml.Requests.index(Map.values(by_id), full_links)
    elements = Map.values(by_id)
    step.(3)

    dispatch = CallTargets.index(targets, elements)
    implementations = dispatch.implementations
    reached = CallTargets.reached(targets)
    lineage = SdmapWebmap.Lineage.flows(full_elements, full_links, implementations, reached)
    variants = CallTargets.variants(targets, by_id)

    aspects = Activity.Aspects.index(full_links, by_id)
    proceeds = SdmapUml.Sequence.proceeds(elements, full_links)

    {calls, calls_on} =
      calls(
        full_links,
        by_id,
        numbers,
        beans,
        {SdmapUml.Sequence.dispatches(full_elements, full_links, targets), dispatch, variants},
        builders,
        requests,
        {aspects.intercepted, proceeds}
      )

    step.(4)

    ctx = %{
      hashes: hashes,
      by_id: by_id,
      numbers: numbers,
      links:
        links(
          input.links ++ shadowed_links,
          numbers,
          SdmapUml.Build.same_operations(full_elements)
        ),
      mermaid: mermaid,
      ids: Map.new(numbers, fn {id, n} -> {n, id} end),
      calls: calls,
      calls_on: calls_on,
      dispatch: dispatch,
      reached: reached,
      variants: variants,
      entries: entries(full_elements, full_links, numbers, beans),
      similar: others.similar,
      joins: joins(full_elements, numbers),
      flow_boxes: MapSet.new(),
      class_flows: %{},
      builders: builders,
      structures: Map.new(structures, fn {key, {hash, _}} -> {key, hash} end),
      aspects: aspects,
      proceeds: proceeds,
      beans: beans,
      intercepting: intercepting(full_links, by_id, numbers, beans, calls),
      requests: requests
    }

    {flows, classes} = flows(boxes, ctx, beans, full_links)
    with_activities = for {file, _} <- classes, into: MapSet.new(), do: file

    ctx = %{
      ctx
      | flow_boxes: flows |> Enum.map(&elem(&1, 0)) |> MapSet.new(),
        class_flows:
          for(
            {class, file} <- class_files(ctx.by_id, full_links),
            MapSet.member?(with_activities, file),
            into: %{},
            do: {class, file}
          )
    }

    step.(5)

    map = %{
      "name" => input.name,
      "sources" => Enum.map(input.sources, &source/1),
      "world" => [layout.width, layout.height],
      "metrics" => %{
        "font_size" => Layout.font_size(),
        "char_width" => Layout.char_width(),
        "line_height" => Layout.line_height(),
        "scale" => Layout.scale(),
        "padding" => Layout.padding()
      },
      "roots" => Enum.map(layout.boxes, &box_json(&1, ctx)),
      "activities" => flows != [],
      "elements" => elements(layout.boxes, ctx),
      "mermaid" => leaf_mermaid(layout.boxes, ctx),
      "element_files" => element_numbers(lineage, used_in, numbers)
    }

    step.(6)
    shown = shown_structures(flows ++ classes, structures, structure_env, numbers)
    step.(7)

    unlisted = unlisted(others.shadows, full_links, by_id)

    # The files are made on all schedulers. What they read is shared as a
    # persistent term, so that each task does not copy it; each function
    # of `file_list/2` takes it from there. Too large to share, it is read
    # by one file after another in this process.
    data = %{
      ctx: ctx,
      shown: shown,
      lineage: lineage,
      used_in: used_in,
      search: fn -> search(by_id, numbers, locations, unlisted) end
    }

    parts = %{
      boxes: boxes,
      hashes: hashes,
      flows: flows,
      classes: classes,
      structures: structures,
      elements: for(n <- element_numbers(lineage, used_in, numbers), do: {n, ctx.ids[n]})
    }

    with_shared(data, fn source ->
      make_files(
        [
          {"uml/map.js", fn -> script("map", [map]) end},
          {"uml/search.js", fn -> script("search", [shared(source).search.()]) end}
          | file_list(source, parts)
        ],
        source,
        input.progress
      )
    end)
  end

  # The files of the diagrams, activities, structures and elements, sorted
  # by path, each with the function that makes it.
  defp file_list(source, parts) do
    %{boxes: boxes, hashes: hashes, flows: flows, classes: classes} = parts

    diagrams =
      for {%Box{inner: inner} = box, _chain} <- boxes, inner != nil do
        hash = hashes[box.id]

        {"uml/d/#{hash}.js",
         fn -> script("diagram", [hash, diagram(box, shared(source).ctx)]) end}
      end

    flow_files =
      for {id, activities} <- flows do
        hash = hashes[id]

        {"uml/f/#{hash}.js",
         fn -> script("flows", flows_args(hash, activities, shared(source).shown)) end}
      end

    class_files =
      for {"c-" <> hash = file, activities} <- classes do
        {"uml/c/#{hash}.js",
         fn -> script("flows", flows_args(file, activities, shared(source).shown)) end}
      end

    structure_files =
      for {s_key, {hash, _found}} <- parts.structures do
        {"uml/s/#{hash}.js", fn -> script("structure", [hash, shared(source).shown[s_key]]) end}
      end

    element_files =
      for {n, id} <- parts.elements do
        {"uml/e/#{n}.js",
         fn ->
           %{lineage: lineage, used_in: used_in, ctx: ctx} = shared(source)
           json = element_flow(id, Map.get(lineage, id), Map.get(used_in, id, []), ctx)
           script("element", [n, json])
         end}
      end

    Enum.sort_by(
      diagrams ++ flow_files ++ class_files ++ structure_files ++ element_files,
      &elem(&1, 0)
    )
  end

  # Makes the files, each from its function, on all schedulers if what
  # they read is shared, else in turn, reporting the files done after each
  # chunk, in order.
  defp make_files(files, source, progress) do
    total = length(files)
    progress.(0, total, "files")

    files
    |> chunks()
    |> map_chunks(source, fn chunk -> Enum.map(chunk, fn {path, make} -> {path, make.()} end) end)
    |> Enum.map_reduce(0, fn made, done ->
      done = done + length(made)
      progress.(done, total, "files")
      {made, done}
    end)
    |> elem(0)
    |> Enum.concat()
  end

  # The arguments of a file of activities: its name, the activities, and
  # the laid out structures of the data types their effects name, by key,
  # if there are any.
  defp flows_args(name, activities, shown) do
    structures =
      for key <- activities |> structure_keys(MapSet.new()) |> Enum.sort(),
          json = shown[key],
          json != nil,
          into: %{},
          do: {key, json}

    if structures == %{}, do: [name, activities], else: [name, activities, structures]
  end

  # Each structure that a file of its own or the effects of an activity
  # show, as JSON by key (`nil` for a key that names none), so that each is
  # laid out only once, however many files show it.
  defp shown_structures(files, structures, env, numbers) do
    keys =
      files
      |> Enum.reduce(MapSet.new(Map.keys(structures)), fn {_, activities}, acc ->
        structure_keys(activities, acc)
      end)

    keys = Enum.sort(keys)

    json =
      shared_map(keys, {structures, env, numbers}, fn key, {structures, env, numbers} ->
        found =
          case structures do
            %{^key => {_hash, found}} -> found
            _ -> key_structure(key, env)
          end

        case found do
          {s, layout, title} -> structure_json(s, layout, title, numbers)
          nil -> nil
        end
      end)

    keys |> Enum.zip(json) |> Map.new()
  end

  # The structure a key names, with its layout and title: a table's data
  # model (`table:` and its id, see SdmapUml.DataModel), the parameters of a
  # method (`method:` and its id), else the structure of a data type or
  # class.
  defp key_structure("table:" <> id, {_resolve, data_models, _by_id}) do
    case SdmapUml.DataModel.of(id, data_models) do
      nil ->
        nil

      dm ->
        {%SdmapUml.Structure{root: nil, nodes: dm.nodes, edges: dm.edges, chains: dm.chains},
         dm.layout, data_models.by_id[id].name}
    end
  end

  defp key_structure("method:" <> id, {resolve, _data_models, by_id}) do
    with %SdmapSdk.Element{type: "function"} = m <- by_id[id],
         %SdmapUml.Structure{} = s <- SdmapUml.Structure.of(m, resolve) do
      {s, SdmapUml.Structure.Layout.layout(s), m.name |> String.split("(", parts: 2) |> hd()}
    else
      _ -> nil
    end
  end

  defp key_structure(key, {resolve, _data_models, _by_id}) do
    with %SdmapSdk.Element{} = e <- resolve.({:key, key}),
         %SdmapUml.Structure{} = s <- SdmapUml.Structure.of(e, resolve) do
      {s, SdmapUml.Structure.Layout.layout(s), e.name}
    else
      _ -> nil
    end
  end

  # The structures that the page loads from files of their own, by key,
  # each with the name of its file (a digest of the key): those of the
  # methods and the data models of the tables shown, and those that the
  # contracts in the regions of beans carry (see SdmapUml.Use).
  defp structures(numbers, boxes, env) do
    contracts =
      for {%Box{regions: %{} = regions}, _} <- boxes,
          region <- [regions.left, regions.right],
          region != nil,
          %{structure: key} <- region.items,
          is_binary(key),
          do: key

    keys = contracts ++ for({id, _} <- numbers, p <- ["method:", "table:"], do: p <> id)

    for {key, found} <- Enum.zip(keys, shared_map(keys, env, &key_structure/2)),
        found != nil,
        into: %{},
        do: {key, {binary_part(SdmapSpec.Id.digest(key), 0, 20), found}}
  end

  # Laying out a structure takes a while (its lines are routed) and each
  # stands alone, so they are laid out side by side, in a few long
  # chunks (each task copies what the function needs, the whole map); the
  # results come in the order of the list, whatever the number of
  # schedulers.
  defp parallel_map([], _fun), do: []

  defp parallel_map(list, fun) do
    list
    |> chunks()
    |> Task.async_stream(&Enum.map(&1, fun),
      max_concurrency: System.schedulers_online(),
      ordered: true,
      timeout: :infinity
    )
    |> Enum.flat_map(fn {:ok, results} -> results end)
  end

  # `parallel_map/2` with `shared` as a second argument, which the tasks
  # read as a persistent term instead of copying it; too large to share,
  # it is read by one item after another in this process.
  defp shared_map(list, shared, fun), do: with_shared(shared, &map_shared(list, &1, fun))

  # `fun` of each item of `list` and the data of `source`: on all
  # schedulers if it is shared, else one item after another.
  defp map_shared(list, {:persistent, _} = source, fun),
    do: parallel_map(list, &fun.(&1, shared(source)))

  defp map_shared(list, {:own, data}, fun), do: Enum.map(list, &fun.(&1, data))

  # Calls `fun` with the source of `data`: `{:persistent, key}` if it is
  # shared as a persistent term for the call, else `{:own, data}`. It is
  # shared if it fits into the VM's literal area (whose size the release
  # sets), leaving room for what is shared while it is; a term that does
  # not fit would abort the VM.
  defp with_shared(data, fun) do
    sizes = literal_area()

    if :erts_debug.flat_size(data) * :erlang.system_info(:wordsize) <=
         div(sizes[:total] - sizes[:used], 2) do
      key = {__MODULE__, make_ref()}
      :persistent_term.put(key, data)

      try do
        fun.({:persistent, key})
      after
        :persistent_term.erase(key)
      end
    else
      fun.({:own, data})
    end
  end

  defp literal_area do
    with {:literal_mmap, literal} <-
           List.keyfind(:erlang.system_info({:allocator, :erts_mmap}), :literal_mmap, 0),
         {:supercarrier, carrier} <- List.keyfind(literal, :supercarrier, 0),
         {:sizes, sizes} <- List.keyfind(carrier, :sizes, 0) do
      sizes
    else
      _ -> [total: 0, used: 0]
    end
  end

  defp shared({:persistent, key}), do: :persistent_term.get(key)
  defp shared({:own, data}), do: data

  # The chunks mapped on all schedulers if their data is shared, else in
  # turn; in order either way.
  defp map_chunks(chunks, {:persistent, _}, fun) do
    chunks
    |> Task.async_stream(fun,
      max_concurrency: System.schedulers_online(),
      ordered: true,
      timeout: :infinity
    )
    |> Stream.map(fn {:ok, made} -> made end)
  end

  defp map_chunks(chunks, {:own, _}, fun), do: Stream.map(chunks, fun)

  # About four chunks for each scheduler.
  defp chunks(list) do
    workers = System.schedulers_online()
    Enum.chunk_every(list, max(div(length(list) + 4 * workers - 1, 4 * workers), 1))
  end

  @doc """
  A data structure (`SdmapUml.Structure`) laid out (such as by
  `SdmapUml.Structure.Layout`, or a table's data model by
  `SdmapUml.DataModel`), as the page draws it: its title, size,
  boxes as `[x, y, w, h, stereotype, name, members, root, refs, number,
  targets]` (each member as its text with visibility, `refs` the indices
  of the members with an association, `number` that of the box's element
  in `numbers`, or `nil`, `targets` `[index, number]` for each member
  whose association ends at an element with a number), edges as `[kind, points, label]` with the points
  flat and the label as `[text, x, y]` or `nil`, and how many classes were
  left out. A structure with `chains` (a table's data model) also has
  `chains`: each the members that stand for the same data, as `[box
  index, member index]`, which the page highlights together.
  """
  @spec structure_json(SdmapUml.Structure.t(), term(), String.t(), %{
          String.t() => non_neg_integer()
        }) :: map()
  def structure_json(s, layout, title, numbers \\ %{}) do
    alias SdmapUml.Structure.Layout, as: StructureLayout
    nodes = Map.new(s.nodes, &{&1.id, &1})

    roles =
      s.edges |> Enum.filter(&(&1.kind == :association)) |> Enum.group_by(& &1.from, & &1.role)

    %{
      "title" => title,
      "size" => [layout.width, layout.height],
      "boxes" =>
        for b <- layout.boxes do
          n = nodes[b.id]
          own = Map.get(roles, b.id, [])

          [
            b.x,
            b.y,
            b.w,
            b.h,
            n.stereotype,
            n.name,
            Enum.map(n.members, &((&1.visibility || "") <> StructureLayout.member_text(&1))),
            if(b.root, do: 1, else: 0),
            for({m, i} <- Enum.with_index(n.members), role(m) in own, do: i),
            n.element && numbers[n.element],
            targets(n, s, nodes, numbers)
          ]
        end,
      "edges" =>
        for e <- layout.edges do
          [
            Atom.to_string(e.kind),
            Enum.flat_map(e.points, &Tuple.to_list/1),
            e.label && [e.label.text, e.label.x, e.label.y]
          ]
        end,
      "more" => s.omitted
    }
    |> put_chains(s.chains, layout.boxes)
  end

  defp put_chains(json, [], _boxes), do: json

  defp put_chains(json, chains, boxes) do
    index = boxes |> Enum.with_index() |> Map.new(fn {b, i} -> {b.id, i} end)

    found =
      for chain <- chains,
          points = for({id, m} <- chain, i = index[id], i != nil, do: [i, m]),
          length(points) > 1,
          do: Enum.sort(points)

    if found == [], do: json, else: Map.put(json, "chains", Enum.sort(found))
  end

  # The member and the element number of each association of a box, by
  # the index of its member: [[index, number]], for targets with a number.
  defp targets(node, s, nodes, numbers) do
    to =
      for %{kind: :association, from: f, role: r, to: t} <- s.edges,
          f == node.id,
          into: %{},
          do: {r, t}

    for {m, i} <- Enum.with_index(node.members),
        t = to[role(m)],
        t != nil,
        n = nodes[t].element && numbers[nodes[t].element],
        n != nil,
        do: [i, n]
  end

  defp role(%{result: true}), do: "result"
  defp role(%{name: name}), do: name

  # The keys of the structures that effects in the activities name: the
  # sixth field of an effect of shape `message`, `table` or `call`.
  defp structure_keys([_name, _tech, shape, dir, deep, key], acc)
       when shape in ["message", "table", "call"] and dir in ["in", "out"] and deep in [0, 1] and
              is_binary(key),
       do: MapSet.put(acc, key)

  defp structure_keys([_name, _tech, shape, dir, deep, key, n], acc)
       when shape in ["message", "table", "call"] and dir in ["in", "out"] and deep in [0, 1] and
              is_binary(key) and is_integer(n),
       do: MapSet.put(acc, key)

  defp structure_keys(list, acc) when is_list(list), do: Enum.reduce(list, acc, &structure_keys/2)

  defp structure_keys(map, acc) when is_map(map),
    do: map |> Map.values() |> Enum.reduce(acc, &structure_keys/2)

  defp structure_keys(_other, acc), do: acc

  # The activities of the behaviours of each bean (see `SdmapWebmap.Activity`),
  # by the bean's box: those of their methods, by element number; also
  # those of the bean's
  # methods that are no behaviours but that code outside the bean calls.
  # Beans without any are left out. And the activities of the methods of
  # classes that are no beans that they reach, by the file of each class.
  defp flows(boxes, ctx, beans, full_links) do
    behaviours =
      for {%Box{behaviours: %{items: items}}, _} <- boxes,
          item <- items,
          into: MapSet.new(),
          do: item.element

    implementations = ctx.dispatch.implementations
    called = called_from_outside(full_links, ctx, beans, behaviours, implementations)

    by_key =
      ctx.by_id
      |> Map.values()
      |> Enum.filter(&(&1.type in ["unit", "function"]))
      |> Enum.sort_by(& &1.id)
      |> Map.new(&{&1.key, &1})

    env = %{
      by_key: by_key,
      by_id: ctx.by_id,
      numbers: ctx.numbers,
      ids: ctx.ids,
      beans: beans,
      behaviours: behaviours,
      roots:
        for(
          %{type: "namespace", key: k} <- Map.values(ctx.by_id),
          into: MapSet.new(),
          do: Activity.root(k)
        ),
      calls: ctx.calls,
      links: ctx.links,
      builders: ctx.builders,
      files: activity_files(boxes, ctx, called),
      classes: class_files(ctx.by_id, full_links),
      calling: calling(full_links, ctx.by_id),
      handed: handed(full_links),
      implementations: implementations,
      dispatch: ctx.dispatch,
      variants: ctx.variants,
      effects:
        Activity.effects(
          full_links,
          ctx.by_id,
          implementations,
          ctx.reached,
          &intercepted(&1, &2, ctx),
          ctx.proceeds
        ),
      offered: Activity.offered(full_links, ctx.by_id),
      aspects: ctx.aspects,
      requests: ctx.requests,
      anonymous: Activity.anonymous_classes(by_key)
    }

    with_activities =
      for {%Box{} = box, _} <- boxes,
          own = box.element && ctx.numbers[box.element],
          items = behaviour_items(box),
          extra = Map.get(called, own, []),
          items != [] or extra != [] do
        {box.id, items, extra, own}
      end

    # The activities of the beans, then those of the classes they reach,
    # read `env` and `ctx` as one shared term.
    with_shared({env, ctx}, fn source ->
      found =
        with_activities
        |> map_shared(source, fn {id, items, extra, own}, {env, ctx} ->
          {activities, outside} = activities(items, extra, own, env, ctx)
          {id, activities, outside}
        end)
        |> Enum.reject(fn {_id, activities, _outside} -> activities == %{} end)

      outside =
        found
        |> Enum.flat_map(&elem(&1, 2))
        |> Enum.concat(own_flows(env))
        |> Enum.uniq_by(& &1.id)
        |> Enum.sort_by(& &1.id)

      classes = Activity.classes(outside, env, class_mapper(source))

      {Enum.map(found, fn {id, activities, _} -> {id, activities} end), Enum.sort(classes)}
    end)
  end

  # Builds the methods of classes for `Activity.classes/3` with the
  # environment of `source` (see `flows/4`).
  defp class_mapper(source) do
    fn methods, fun -> map_shared(methods, source, fn m, {env, _ctx} -> fun.(m, env) end) end
  end

  # The methods with a control flow of the classes that no bean
  # represents, other than synthetic ones (a lambda's body opens from the
  # method around it) and those whose activity a bean's file holds (the
  # behaviours of a bean that a factory method makes): the page opens the
  # activity of each from its class's box, whether or not a bean reaches
  # it.
  defp own_flows(env) do
    for {_, %{type: "function", attributes: attributes} = m} <- env.by_key,
        is_map(Map.get(attributes, "control_flow")),
        "synthetic" not in Map.get(attributes, "access", []),
        not Map.has_key?(env.files, m.id),
        Activity.class_file(m, env) != nil,
        do: m
  end

  # The file of each class that has methods with a control flow and that
  # no bean represents (see `SdmapWebmap.Activity.class_file/2`): `c-` and
  # a digest of its id.
  defp class_files(by_id, full_links) do
    beans = for %{type: "represents", to: to} <- full_links, into: MapSet.new(), do: to

    for {_, %{type: "function", parent: parent, attributes: attributes}} <- by_id,
        is_binary(parent) and is_map(Map.get(attributes, "control_flow")),
        not MapSet.member?(beans, parent),
        match?(%{type: "unit"}, by_id[parent]),
        uniq: true,
        into: %{},
        do: {parent, "c-" <> binary_part(SdmapSpec.Id.digest(parent), 0, 20)}
  end

  defp behaviour_items(%Box{behaviours: %{items: items}}), do: items
  defp behaviour_items(%Box{}), do: []

  # The methods of beans that are no behaviours (nor serve an entry), that
  # have a control flow, and that a method outside their bean calls, also
  # through dispatch: by the number of the bean.
  defp called_from_outside(full_links, ctx, beans, behaviours, implementations) do
    bean_of = fn id ->
      case ctx.by_id[id] do
        %{type: "function", parent: parent} when is_binary(parent) ->
          beans[ctx.numbers[parent]]

        _ ->
          nil
      end
    end

    found =
      for %{type: "calls", from: from, to: to} <- full_links,
          callee <- [ctx.by_id[to] | Map.get(implementations, to, [])],
          callee != nil,
          bean = bean_of.(callee.id),
          bean != nil and bean != bean_of.(from),
          not MapSet.member?(behaviours, callee.id),
          is_map(Map.get(callee.attributes, "control_flow")),
          do: {bean, callee}

    found
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {bean, methods} ->
      {bean, methods |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.id)}
    end)
  end

  # From which method to which code a call may lead that only may run.
  defp handed(links) do
    for %{type: "calls", attributes: %{"handed" => true}} = l <- links,
        into: MapSet.new(),
        do: {l.from, l.to}
  end

  # The methods that call a method of the application.
  defp calling(full_links, by_id) do
    for %{type: "calls", from: from, to: to} <- full_links,
        match?(%{type: "function"}, by_id[to]),
        into: MapSet.new(),
        do: from
  end

  defp activities(items, extra, own, env, ctx) do
    items
    |> Enum.flat_map(&shown_methods(&1, ctx))
    |> Enum.concat(extra)
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(& &1.id)
    |> then(&Activity.bean(&1, env, own))
  end

  # The methods whose activities a behaviour box shows.
  defp shown_methods(item, ctx) do
    for id <- [item.element],
        Map.has_key?(ctx.numbers, id),
        e = ctx.by_id[id],
        e != nil,
        do: e
  end

  # The file (the hash of the bean's box) that holds the activity of each
  # behaviour with a control flow, by element id.
  defp activity_files(boxes, ctx, called) do
    for {%Box{} = box, _} <- boxes,
        own = box.element && ctx.numbers[box.element],
        e <-
          Enum.flat_map(behaviour_items(box), &shown_methods(&1, ctx)) ++
            Map.get(called, own, []),
        is_map(Map.get(e.attributes, "control_flow")),
        into: %{},
        do: {e.id, ctx.hashes[box.id]}
  end

  defp script(function, args) do
    [
      "SDMAP_UML.",
      function,
      "(",
      Enum.intersperse(Enum.map(args, &CanonicalJson.encode!/1), ","),
      ");\n"
    ]
  end

  defp source(s),
    do: %{
      "id" => s.id,
      "type" => s.type,
      "mode" => Atom.to_string(s.mode),
      "snapshot" => s.snapshot
    }

  # Every box with the ids of the boxes above it, depth first.
  defp walk(%Box{} = box, chain) do
    chain = chain ++ [box.id]
    [{box, chain} | Enum.flat_map(box.children ++ cards(box), &walk(&1, chain))]
  end

  # The boxes of the cards of a diagram's lines (see `diagram/2`).
  defp cards(%Box{paths: paths}), do: for(%Path{card: %{box: b}} <- paths, do: b)

  # Digests of box ids as file names; long enough not to collide.
  defp hashes(boxes) do
    hashes =
      Map.new(boxes, fn {box, _} -> {box.id, binary_part(SdmapSpec.Id.digest(box.id), 0, 20)} end)

    if map_size(hashes) != hashes |> Map.values() |> Enum.uniq() |> length(),
      do: raise("box file names collide")

    hashes
  end

  # Where each element is shown first: the box files down to its box and
  # whether it is a member line there. A box comes before its children.
  defp locations(boxes, hashes) do
    boxes
    |> Enum.flat_map(fn {box, chain} ->
      path = Enum.map(chain, &hashes[&1])
      own = if box.element, do: [{box.element, {path, 0}}], else: []

      own ++
        for(%Line{element: e} <- member_lines(box), e != nil, do: {e, {path, 1}}) ++
        for(e <- region_elements(box), do: {e, {path, 1}})
    end)
    |> Enum.reverse()
    |> Map.new()
  end

  # An element that a representer stands for and that no box shows lies
  # where its representer is: the class of a bean, and the methods its
  # class box would show (see `SdmapUml.Build`) that the bean does not show
  # as behaviours. Plain getters and setters are accesses of their field,
  # lambda bodies and static initializers no methods of their own.
  defp at_representers(locations, shadows, by_id) do
    for {id, by} <- shadows,
        not Map.has_key?(locations, id),
        operation?(by_id[id]),
        {:ok, {path, _member}} <- [Map.fetch(locations, by)],
        into: locations,
        do: {id, {path, 0}}
  end

  defp operation?(%{type: "function"} = m) do
    "synthetic" not in Map.get(m.attributes, "access", []) and
      m.attributes["kind"] != "static_initializer" and
      not match?(%{"name" => _, "access" => _}, m.attributes["property"])
  end

  defp operation?(_element), do: true

  # The contracts in the regions beside a bean.
  defp region_elements(%Box{regions: nil}), do: []

  defp region_elements(%Box{regions: regions}),
    do: for(r <- [regions.left, regions.right], r != nil, c <- r.items, do: c.element)

  # The lines of a box that may name an element: its own lines and the
  # names of its behaviours.
  defp member_lines(%Box{behaviours: nil} = box), do: box.lines
  defp member_lines(%Box{behaviours: bs} = box), do: box.lines ++ Enum.map(bs.items, & &1.line)

  # For each element number: its links out and in to shown elements, as
  # [direction, other element number, link type, heuristic]. A link to a
  # gRPC operation that the map shows as the same operation in another
  # namespace (see `SdmapUml.Build.same_operations/1`) goes to that one, once.
  defp links(links, numbers, same) do
    number = fn id -> numbers[id] || numbers[same[id]] end

    links
    |> Enum.flat_map(fn l ->
      h = if Map.get(l.attributes, "heuristic") == true, do: 1, else: 0
      type = link_label(l)

      case {number.(l.from), number.(l.to)} do
        {nil, _} -> []
        {_, nil} -> []
        {from, to} -> [{from, ["out", to, type, h]}, {to, ["in", from, type, h]}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {n, list} -> {n, list |> Enum.sort() |> Enum.uniq()} end)
  end

  # The type of a link, and of a dependency also its scope and when it holds.
  defp link_label(%{type: "depends_on", attributes: %{"scope" => scope} = attributes}) do
    notes =
      [scope] ++
        if(attributes["optional"], do: ["optional"], else: []) ++
        for(profile <- attributes["profiles"] || [], do: "only with profile " <> profile)

    "depends_on (#{Enum.join(notes, ", ")})"
  end

  defp link_label(link), do: link.type

  # For each method: the methods it calls, in order, as [method number,
  # number of the method's class], and the number of the bean that
  # represents that class, if any, for the sequence diagrams of the page
  # and the flows of behaviours. A call of a plain getter or setter (see
  # `SdmapUml`), which the page does not show as a method, is ["get" or
  # "set", the field's name, class number] and the bean, if any. The
  # calls of a lambda body (a synthetic method, which the page does not
  # show) count as calls of the method around it. Only shown methods.
  #
  # A dispatched call (a call node with `dispatch: true`) runs what
  # `SdmapReach.Dispatch.targets/5` gives for it, as in activities, at each
  # place in the control flow that makes it. With several targets, it is
  # ["alt", the called method's name with its class, [each target as a
  # call on the lifeline of its class, nil for a lambda], [the label of
  # each target]]; also with none for an extension point (see
  # `SdmapUml.Sequence.dispatches/3`), since more may come at run time.
  # With one target, it is a call of it, on the lifeline of the class
  # that inherits it, if it does; but an alt of that target for a call on
  # `this` in the calls of a method for a class below its own (see
  # `calls_on/5`), so that the sequence names the class there.
  #
  # A run of calls that only prepare messages (see `SdmapUml.Prepare`) is
  # ["prepare", the label of the step], whether or not the page shows
  # the methods.
  #
  # A method whose calls make requests or publish (see `SdmapUml.Requests`)
  # lists its calls in the order of its control flow, each such call as
  # ["request", technology and contract with the messages it sends (and
  # "(heuristic)" for links found by a heuristic), the messages it
  # receives, [the shown methods that handle it, each as a call]]. A
  # getter or setter of a class that no component represents (such as a
  # message) stays on the caller's lifeline.
  #
  # Where a method goes on to what it intercepts (its step `proceed`), it
  # has ["proceed", [the first of the methods that run there, each as a
  # call], how many there are]. What it calls before and behind that is
  # there twice.
  defp calls(links, by_id, numbers, beans, dispatching, builders, requests, round) do
    {dispatches, dispatch, variants} = dispatching
    {intercepted, proceeds} = round

    ordered =
      for {id, calls} <- with_proceeding(SdmapUml.Sequence.calls(links), proceeds),
          into: %{},
          do: {id, SdmapUml.Sequence.with_proceed(calls, proceeds[id])}

    ids = Map.new(numbers, fn {id, n} -> {n, id} end)

    env = %{
      ordered: ordered,
      by_id: by_id,
      by_key: for(e <- Map.values(by_id), e.type == "function", into: %{}, do: {e.key, e}),
      numbers: numbers,
      dispatches: dispatches,
      dispatch: dispatch,
      this: nil,
      builders: builders,
      requests: requests,
      intercepted: intercepted,
      messages: messages(links, by_id),
      components:
        for({c, b} <- beans, match?(%{type: "component"}, by_id[ids[b]]), into: %{}, do: {c, b})
    }

    froms = Map.keys(ordered) ++ Map.keys(requests.links)

    plain =
      for from <- Enum.uniq(froms),
          Map.has_key?(numbers, from),
          match?(%{type: "function"}, by_id[from]),
          into: %{},
          do: {from, calls_json(from, env, beans)}

    on =
      for {from, classes} <- variants,
          list = plain[from],
          list != nil,
          on = calls_on(from, classes, list, env, beans),
          on != %{},
          into: %{},
          do: {from, on}

    {plain, on}
  end

  # A method that goes on may call no other method of the map.
  defp with_proceeding(calls, proceeds),
    do: proceeds |> Map.new(fn {id, _} -> {id, []} end) |> Map.merge(calls)

  defp calls_json(from, env, beans) do
    from
    |> method_calls(env)
    |> prepare_steps()
    |> uniq_calls()
    |> Enum.flat_map(&call_json(&1, env, beans))
  end

  # The calls of a method that runs for an object of a class below its
  # own (see `SdmapReach.Dispatch.variants/1`), by the class's number, where
  # they differ.
  defp calls_on(from, classes, plain, env, beans) do
    for class <- classes,
        n = env.numbers[class.id],
        n != nil,
        list = calls_json(from, %{env | this: class}, beans),
        list != plain,
        into: %{},
        do: {Integer.to_string(n), list}
  end

  defp method_calls(from, env) do
    method = env.by_id[from]
    placement = SdmapUml.Requests.place(method, env.requests)

    if placement.calls == %{},
      do: visible_calls(from, env, [from]),
      else: flow_calls(method, placement, env)
  end

  # The calls in the order of the method's control flow, with the calls
  # that make requests in their place.
  defp flow_calls(method, placement, env) do
    proceeds = SdmapReach.Order.proceeds(method.attributes)

    for {%{"kind" => "call", "method" => key}, i} <-
          Enum.with_index(method.attributes["control_flow"]["nodes"]),
        call <- placed_call(key, i, method, placement, env) ++ proceed(i == proceeds, method.id),
        do: call
  end

  defp placed_call(_key, i, _method, %{joined: joined}, _env) when is_map_key(joined, i), do: []

  defp placed_call(key, i, method, placement, env),
    do: flow_call(key, placement.calls[i], {method.id, i}, env)

  defp proceed(here?, id), do: if(here?, do: [{:proceed, id}], else: [])

  defp flow_call(_key, [_ | _] = links, _site, _env), do: [{:request, links}]

  defp flow_call(key, nil, {from, _} = site, env) do
    target = env.by_key[key]
    prepared = SdmapUml.Prepare.step(key, env.builders)

    cond do
      prepared -> [{:prepare, [prepared]}]
      target == nil or target.id == from -> []
      true -> visible_call(site, target.id, target, env, [from])
    end
  end

  # Each call once, except steps that prepare a message and requests,
  # which stand where they happen, and calls before and behind the place
  # where the code goes on to what it intercepts (the first, if a method
  # that it calls, such as a lambda, has it too).
  defp uniq_calls(calls) do
    {kept, _} =
      Enum.reduce(calls, {[], MapSet.new()}, fn
        {kind, _} = c, {acc, seen} when kind in [:prepare, :request] ->
          {[c | acc], seen}

        {:proceed, _} = c, {acc, seen} ->
          if :proceed in seen, do: {acc, seen}, else: {[c | acc], MapSet.new([:proceed])}

        c, {acc, seen} ->
          if MapSet.member?(seen, c), do: {acc, seen}, else: {[c | acc], MapSet.put(seen, c)}
      end)

    Enum.reverse(kept)
  end

  # The names of the messages each contract carries: those it takes
  # (requests) and those it gives back, sorted.
  defp messages(links, by_id) do
    for %{type: "carries", from: from, to: to, attributes: a} <- links,
        %{name: name} <- [by_id[to]],
        reduce: %{} do
      acc ->
        side = if a["role"] == "response", do: :out, else: :in

        Map.update(
          acc,
          from,
          %{side => [name]},
          &Map.update(&1, side, [name], fn l -> Enum.sort([name | l]) end)
        )
    end
  end

  defp call_json({:alt, called, methods}, env, beans) do
    shown =
      for m <- methods,
          Map.has_key?(env.numbers, m.id),
          c <- call_json(m.id, env, beans),
          do: c

    [["alt", called_name(called, env.by_id), shown]]
  end

  defp call_json({:alt, called, {owner, _i}, targets}, env, beans) do
    shown =
      for {class, m} <- targets,
          class == nil or Map.has_key?(env.numbers, m.id),
          do: {target_json(class, m, env, beans), target_label(class, m, owner, env)}

    [
      [
        "alt",
        called_name(called, env.by_id),
        Enum.map(shown, &elem(&1, 0)),
        Enum.map(shown, &elem(&1, 1))
      ]
    ]
  end

  defp call_json({:on, method, class}, env, beans),
    do: [target_json(env.by_id[class], env.by_id[method], env, beans)]

  defp call_json({:proceed, id}, env, beans) do
    {methods, count} = Map.get(env.intercepted, id, {[], 0})
    shown = for m <- methods, Map.has_key?(env.numbers, m), c <- call_json(m, env, beans), do: c
    [["proceed", shown, count]]
  end

  defp call_json({:prepare, prepared}, _env, _beans),
    do: [["prepare", SdmapUml.Prepare.label(prepared)]]

  defp call_json({:request, links}, env, beans) do
    contracts = for l <- links, c = env.by_id[l.to], c != nil, uniq: true, do: c

    sent = Enum.flat_map(contracts, &(get_in(env.messages, [&1.id, :in]) || []))
    received = Enum.flat_map(contracts, &(get_in(env.messages, [&1.id, :out]) || []))

    handlers =
      for {h, _possible} <- SdmapUml.Requests.handlers(links, env.requests),
          Map.has_key?(env.numbers, h.id),
          c <- call_json(h.id, env, beans),
          do: c

    [
      [
        "request",
        request_label(contracts, sent) <>
          if(Enum.all?(links, &(&1.attributes["heuristic"] == true)),
            do: " (heuristic)",
            else: ""
          ),
        received |> Enum.uniq() |> Enum.join(", "),
        handlers
      ]
    ]
  end

  defp call_json({:state, kind, field, class}, env, _beans) do
    case env.numbers[class] do
      nil -> []
      n -> [with_bean([kind, field, n], n, env.components)]
    end
  end

  defp call_json(to, env, beans) do
    class = class_number(env.by_id[to], env.numbers) || env.numbers[to]
    [with_bean([env.numbers[to], class], class, beans)]
  end

  # "grpc Pricing/GetQuote (Basket)": technology, contract (a gRPC method
  # without its package) and the messages it sends.
  defp request_label(contracts, sent) do
    names =
      contracts
      |> Enum.map(fn c ->
        tech = get_in(c.attributes, ["contract", "technology"])
        name = SdmapUml.Requests.contract_name(c)
        if tech, do: tech <> " " <> name, else: name
      end)
      |> Enum.uniq()
      |> Enum.join(" | ")

    case Enum.uniq(sent) do
      [] -> names
      list -> names <> " (" <> Enum.join(list, ", ") <> ")"
    end
  end

  defp with_bean(call, class, beans) do
    case beans[class] do
      nil -> call
      bean -> call ++ [bean]
    end
  end

  # For each shown class that a shown bean represents: the bean's number
  # (the lowest, if several represent it). Generated code (a setup
  # component of kind `descriptors`) is no bean: calls of it are internal.
  defp beans(links, numbers, by_id) do
    for %{type: "represents", from: bean, to: class} <- links,
        not generated_code?(by_id[bean]),
        b = numbers[bean],
        c = numbers[class],
        b != nil and c != nil,
        reduce: %{} do
      acc -> Map.update(acc, c, b, &min(&1, b))
    end
  end

  # A target of a dispatched call as a call: on the lifeline of the
  # class (and the bean that represents it), nil for a lambda.
  defp target_json(nil, _method, _env, _beans), do: nil

  defp target_json(class, method, env, beans) do
    n = env.numbers[class.id] || class_number(method, env.numbers)
    with_bean([env.numbers[method.id], n], n, beans)
  end

  # The guard of a target, as the branches of activities name it; a
  # lambda of the caller's own class (`owner`) without the class.
  defp target_label(nil, %{parent: owner} = method, owner, _env),
    do: method |> SdmapUml.Sequence.alternative("") |> String.trim()

  defp target_label(nil, method, _owner, env) do
    class =
      case env.by_id[method.parent] do
        %SdmapSdk.Element{type: "unit"} = c -> SdmapReach.Dispatch.class_name(env.dispatch, c)
        _ -> method.parent || method.key
      end

    SdmapUml.Sequence.alternative(method, class)
  end

  defp target_label(class, _method, _owner, env),
    do: SdmapReach.Dispatch.class_name(env.dispatch, class)

  defp visible_calls(id, env, seen) do
    Enum.flat_map(Map.get(env.ordered, id, []), fn step ->
      to = if is_tuple(step), do: elem(step, 1), else: step
      target = env.by_id[to]

      cond do
        step == :proceed ->
          [{:proceed, id}]

        target == nil or to in seen ->
          []

        prepared = SdmapUml.Prepare.step(target.key, env.builders) ->
          [{:prepare, [prepared]}]

        true ->
          visible_call(id, to, target, env, seen)
      end
    end)
  end

  # The calls of a lambda body: in the order of its control flow, with
  # its requests in their place, if it makes any.
  defp lambda_calls(lambda, env, seen) do
    placement = SdmapUml.Requests.place(lambda, env.requests)

    if placement.calls == %{},
      do: visible_calls(lambda.id, env, seen),
      else: flow_calls(lambda, placement, env)
  end

  # `site` is the id of the calling method, or with the index of the
  # call's node in its control flow.
  defp visible_call(site, to, target, env, seen) do
    id = with {id, _} <- site, do: id
    methods = Map.get(env.dispatches, {id, to})

    if "synthetic" in Map.get(target.attributes, "access", []) do
      lambda_calls(target, env, [to | seen])
    else
      case dispatched(site, target, is_list(methods), env) do
        [] ->
          plain_call(to, target, methods, env)

        sites ->
          Enum.flat_map(sites, &site_calls(&1, to, target, env))
      end
    end
  end

  defp site_calls(:plain, to, target, env), do: plain_call(to, target, nil, env)
  defp site_calls(call, _to, _target, _env), do: [call]

  defp plain_call(to, target, methods, env) do
    cond do
      is_list(methods) -> [{:alt, target, methods}]
      Map.has_key?(env.numbers, to) -> [to]
      accessor = state_access(target) -> [accessor]
      true -> []
    end
  end

  # The dispatched calls of `target` that the caller's control flow
  # makes (at `site`'s node only, if given), in its order, each with
  # what it runs: :plain for a call that runs `target` itself (or, unless
  # it is an extension point, nothing the map knows). Empty if all are
  # :plain or the flow makes none.
  defp dispatched(site, target, extension?, env) do
    {id, at} = with id when is_binary(id) <- site, do: {id, nil}
    caller = env.by_id[id]
    nodes = get_in(caller.attributes, ["control_flow", "nodes"]) || []

    sites =
      for {%{"kind" => "call", "method" => key, "dispatch" => true} = n, i} <-
            Enum.with_index(nodes),
          key == target.key and at in [nil, i],
          do:
            site_call(
              SdmapReach.Dispatch.targets(env.dispatch, target, n, caller, env.this),
              target,
              {caller.parent, i},
              mode(extension?, n, env)
            )

    if Enum.all?(sites, &(&1 == :plain)), do: [], else: sites
  end

  # How a call with no or one target shows: :this for a call on `this`
  # where the method runs for an object of a class below its own.
  defp mode(_extension?, %{"this" => true}, %{this: %SdmapSdk.Element{}}), do: :this
  defp mode(extension?, _node, _env), do: extension?

  # On `this`, for an object of a class below the method's own, a call
  # with one target stays an alt, so that the sequence names the class.
  defp site_call([{_class, _m}] = targets, target, i, :this), do: {:alt, target, i, targets}
  defp site_call([], target, i, true), do: {:alt, target, i, []}
  defp site_call([], _target, _i, _mode), do: :plain
  defp site_call([{nil, _lambda}] = targets, target, i, _), do: {:alt, target, i, targets}

  defp site_call([{class, m}], target, _i, _) do
    if m.id == target.id and class.id == target.parent, do: :plain, else: {:on, m.id, class.id}
  end

  defp site_call(targets, target, i, _), do: {:alt, target, i, targets}

  # Joins each run of calls that prepare messages into one step.
  defp prepare_steps(calls) do
    calls
    |> Enum.reduce([], fn
      {:prepare, more}, [{:prepare, before} | acc] ->
        [{:prepare, SdmapUml.Prepare.join(before, more)} | acc]

      call, acc ->
        [call | acc]
    end)
    |> Enum.reverse()
  end

  # The called method of a dispatched call with its class, such as
  # `Greeting.greet()`.
  defp called_name(called, by_id) do
    case by_id[called.parent] do
      %{type: "unit", name: class} -> class <> "." <> called.name
      _ -> called.name
    end
  end

  # A plain getter or setter (the method attribute `property`) as an
  # access of its field.
  defp state_access(%{type: "function", parent: parent, attributes: %{"property" => p}})
       when is_binary(parent) do
    case p do
      %{"name" => field, "access" => "read"} when is_binary(field) ->
        {:state, "get", field, parent}

      %{"name" => field, "access" => "write"} when is_binary(field) ->
        {:state, "set", field, parent}

      _ ->
        nil
    end
  end

  defp state_access(_element), do: nil

  # The lifeline of a method is its class; anything else (such as a bean
  # that a call moved to in a view) is its own.
  defp class_number(%{type: "function", parent: parent}, numbers) when is_binary(parent),
    do: numbers[parent]

  defp class_number(_element, _numbers), do: nil

  # For each entry element (an HTTP endpoint, a scheduled job, …): the
  # methods that serve it, as [method number, number of the method's
  # class] and the bean that represents the class, if any.
  defp entries(elements, links, numbers, beans) do
    elements
    |> SdmapUml.Sequence.entry_points(links)
    |> Enum.filter(
      &(Map.has_key?(numbers, &1.element.id) and Map.has_key?(numbers, &1.method.id))
    )
    |> Enum.group_by(& &1.element.id, fn e ->
      class = class_number(e.method, numbers) || numbers[e.method.id]
      with_bean([numbers[e.method.id], class], class, beans)
    end)
  end

  # What the element represents, or is represented by, in another view.
  # The structures that an estimate names similar to this one and that the
  # view shows, by element number: [number, value, field pairs].
  defp with_similar(json, similar, numbers) do
    case for(
           [other, value, pairs] <- similar,
           n = numbers[other],
           n != nil,
           do: [n, value, pairs]
         ) do
      [] -> json
      shown -> Map.put(json, "similar", shown)
    end
  end

  # A method says how the code reads it (`label`, if more than its name)
  # and names the file of its data structure, if it has one.
  defp with_signature(json, %SdmapSdk.Element{type: "function"} = e, structures) do
    label = SdmapUml.Signature.label(e)
    json = if label != e.name, do: Map.put(json, "label", label), else: json

    case structures["method:" <> e.id] do
      nil -> json
      hash -> Map.put(json, "structure", hash)
    end
  end

  defp with_signature(json, _element, _structures), do: json

  # What a call runs, if something intercepts it (see `Activity.effects/6`).
  defp intercepted(from, to, ctx) do
    {caller, callee} = {parent(from, ctx), parent(to, ctx)}
    running = Activity.Aspects.running(ctx.aspects, to, callee, caller)
    running && {running, caller == callee}
  end

  # A method that something intercepts, or that calls methods that
  # something intercepts, holds the frames of its sequence diagram (see
  # `SdmapWebmap.Activity.Aspects`): `own`, those round the whole flow, and
  # `calls`, `[method, frames]` for each method it calls with any, by
  # number, with a mark (`[method, frames, mark]`) if what intercepts the
  # method does not always let it run. A frame of the application's code
  # also has its methods, `[label, kind, detail, before, after]`: those that
  # run before what it frames and those after it, each as a call. Left out
  # where there are none, so maps without cross-cutting behaviour stay as
  # they were.
  defp with_aspects(json, %SdmapSdk.Element{type: "function"} = e, calls, ctx) do
    index = ctx.aspects
    write = &frame_json(&1, ctx)
    own = Activity.Aspects.own(index, e.id, write)

    called =
      for [n | _] <- flat_calls(calls),
          is_integer(n),
          callee = ctx.ids[n],
          callee != nil,
          uniq: true,
          do: {n, callee}

    framed =
      for {n, callee} <- Enum.sort(called),
          {[_ | _] = frames, runs} <- [
            Activity.Aspects.call(index, callee, parent(callee, ctx), e.parent, write)
          ],
          do: if(runs == :always, do: [n, frames], else: [n, frames, SdmapUml.Aspects.mark(runs)])

    if own == [] and framed == [],
      do: json,
      else: Map.put(json, "aspects", %{"own" => own, "calls" => framed})
  end

  defp with_aspects(json, _element, _calls, _ctx), do: json

  defp frame_json(frame, ctx) do
    {before, later} = SdmapUml.Aspects.code(frame)

    calls = fn ids ->
      for id <- ids,
          %{type: "function"} = m <- [ctx.by_id[id]],
          n = ctx.numbers[id],
          n != nil,
          class = class_number(m, ctx.numbers) || n,
          do: with_bean([n, class], class, ctx.beans)
    end

    case {calls.(before), calls.(later)} do
      {[], []} -> frame.json
      {before, later} -> frame.json ++ [before, later]
    end
  end

  defp parent(id, ctx) do
    case ctx.by_id[id] do
      %SdmapSdk.Element{parent: parent} -> parent
      _ -> nil
    end
  end

  defp with_entries(json, []), do: json
  defp with_entries(json, entries), do: Map.put(json, "entry", entries)

  # A method with calls also names its class, the first lifeline of its
  # sequence diagram.
  defp with_calls(json, [], _class), do: json

  defp with_calls(json, calls, class),
    do: json |> Map.put("calls", calls) |> Map.put("class", class)

  # The calls of a method for objects of classes below its own, by their
  # number, where they differ (see `calls/7`).
  defp with_calls_on(json, nil), do: json
  defp with_calls_on(json, on), do: Map.put(json, "calls_on", on)

  defp diagram(%Box{} = box, ctx) do
    elements = elements(box.children ++ cards(box), ctx)
    # The cards of the events of lines (see `SdmapUml.Layout.Path`) follow
    # the children; a line names its card by its place in "boxes".
    cards = cards(box)
    first_card = length(box.children)

    {paths, _} =
      Enum.map_reduce(box.paths, first_card, fn
        %Path{card: nil} = p, n -> {path_json(p, ctx.hashes), n}
        p, n -> {path_json(p, ctx.hashes) ++ [card_json(p.card, n)], n + 1}
      end)

    %{
      "boxes" => Enum.map(box.children ++ cards, &box_json(&1, ctx)),
      "paths" => paths,
      "relations" => Enum.map(box.relations, &relation_json(&1, ctx.hashes)),
      "mermaid" => Map.get(ctx.mermaid, box.id),
      "elements" => elements,
      "children_mermaid" => leaf_mermaid(box.children, ctx)
    }
    |> with_names(names(box.children, elements, ctx))
  end

  # The names of the elements that the flows of the behaviours in these
  # boxes name (the methods they call and their beans or classes) and that
  # the file does not hold already, by element number, so that the page
  # draws the flows without the search index.
  defp names(boxes, elements, ctx) do
    for %Box{behaviours: %{items: items}} = b <- boxes,
        id <- Enum.map(items, & &1.element) ++ serving(b, ctx),
        e = elements[Integer.to_string(ctx.numbers[id] || -1)],
        e != nil,
        call <- named_calls(Map.get(e, "calls", [])) ++ Map.get(e, "entry", []),
        n <- call,
        is_integer(n),
        not Map.has_key?(elements, Integer.to_string(n)),
        into: %{} do
      # A method as the code reads it, as the flows label it.
      {Integer.to_string(n), SdmapUml.Signature.label(ctx.by_id[ctx.ids[n]])}
    end
  end

  # Those calls, and the methods that run where code goes on to them.
  defp named_calls(calls),
    do:
      flat_calls(calls) ++
        Enum.flat_map(calls, &if(hd(&1) == "proceed", do: Enum.at(&1, 1), else: []))

  @flow_inline_depth 4

  # Calls with the alternatives of dispatched calls in their place.
  defp flat_calls(calls),
    do:
      Enum.flat_map(calls, fn
        ["alt", _name, alternatives | _guards] -> Enum.reject(alternatives, &is_nil/1)
        call -> [call]
      end)

  # The methods whose calls the flows of a bean's behaviours need: the
  # bean's own helpers (methods that are not behaviours) that its
  # behaviours call, a few calls deep, as the page follows them
  # (FLOW_INLINE_DEPTH in uml.js).
  # Also its methods that intercept others and call any, behaviours or not:
  # the frames of the flows show their calls.
  defp serving(%Box{} = b, ctx) do
    own = b.element && ctx.numbers[b.element]
    items = if b.behaviours, do: Enum.map(b.behaviours.items, & &1.element), else: []
    code = Map.get(ctx.intercepting, own, []) -- items
    first = items ++ code
    code ++ helpers(first, own, MapSet.new(items), ctx, @flow_inline_depth, MapSet.new(first))
  end

  # The methods that intercept others and call any, by the number of the
  # bean that represents their class, sorted.
  defp intercepting(links, by_id, numbers, beans, calls) do
    ids = for %{type: "intercepts", from: id} <- links, is_map_key(calls, id), uniq: true, do: id

    ids
    |> Enum.sort()
    |> Enum.group_by(&beans[class_number(by_id[&1], numbers)])
    |> Map.delete(nil)
  end

  defp helpers(_ids, _own, _items, _ctx, 0, _seen), do: []

  defp helpers(ids, own, items, ctx, depth, seen) do
    next =
      for id <- ids,
          [n, _class, ^own] <- flat_calls(Map.get(ctx.calls, id, [])),
          is_integer(n),
          callee = ctx.ids[n],
          not MapSet.member?(items, callee),
          not MapSet.member?(seen, callee),
          uniq: true,
          do: callee

    case next do
      [] -> []
      _ -> next ++ helpers(next, own, items, ctx, depth - 1, MapSet.union(seen, MapSet.new(next)))
    end
  end

  defp with_names(json, names) when names == %{}, do: json
  defp with_names(json, names), do: Map.put(json, "names", names)

  # Mermaid text of class-like boxes without an inner diagram of their own.
  defp leaf_mermaid(boxes, ctx) do
    for %Box{inner: nil, id: id} <- boxes, text = ctx.mermaid[id], text != nil, into: %{} do
      {ctx.hashes[id], text}
    end
  end

  defp box_json(%Box{} = b, ctx) do
    %{
      "h" => ctx.hashes[b.id],
      "kind" => Atom.to_string(b.kind),
      "element" => b.element && ctx.numbers[b.element],
      "rect" => [b.x, b.y, b.w, b.h],
      "lines" => Enum.map(b.lines, &line_json(&1, ctx.numbers)),
      "separators" => b.separators,
      "inner" => b.inner && [b.inner.x, b.inner.y, b.inner.w, b.inner.h, b.inner.scale],
      "layers" => b.layers
    }
    |> with_ports(b.ports, ctx)
    |> with_feeds(b.feeds, ctx)
    |> with_flows(MapSet.member?(ctx.flow_boxes, b.id))
    |> with_class_flows(b.element && ctx.class_flows[b.element])
    |> with_behaviours(b, ctx)
    |> with_model(b, ctx)
  end

  # A table names the file of its data model, shown when zooming into it.
  defp with_model(json, %Box{kind: :table, element: id}, ctx) when is_binary(id) do
    case ctx.structures["table:" <> id] do
      nil -> json
      hash -> Map.put(json, "model", hash)
    end
  end

  defp with_model(json, _box, _ctx), do: json

  # The lines from the inner ports of a part to its beans, or from the
  # ports of a bean to the contracts beside it (see `SdmapUml.Layout.Box`),
  # in the units of the part's inner diagram or of the bean, each as
  # [kind, back (1 for a response), element number of the bean or the
  # contract, [x, y, ...]] from the port on, and in a part [x, y] at the
  # end where the line meets the bean's ball or socket once that shows.
  # A line from the end of a line between parts has that end (or null)
  # and then a 1. Other boxes leave the key out.
  defp with_feeds(json, [], _ctx), do: json

  defp with_feeds(json, feeds, ctx) do
    Map.put(
      json,
      "feeds",
      for f <- feeds do
        [
          Atom.to_string(f.kind),
          if(f.back, do: 1, else: 0),
          ctx.numbers[f.element],
          Enum.flat_map(f.points, &Tuple.to_list/1)
        ] ++
          cond do
            Map.get(f, :line) -> [f.glyph && Tuple.to_list(f.glyph), 1]
            f.glyph -> [Tuple.to_list(f.glyph)]
            true -> []
          end
      end
    )
  end

  # A bean whose behaviours have activities says so: they are in
  # `f/<box>.js`, which the page loads when it draws them.
  defp with_flows(json, false), do: json
  defp with_flows(json, true), do: Map.put(json, "flows", 1)

  # A class whose methods have activities names the file that holds them
  # (`c/<digest>.js`, see `class_files/2`), from which the page opens the
  # activity of a method selected in its box.
  defp with_class_flows(json, nil), do: json
  defp with_class_flows(json, file), do: Map.put(json, "cf", file)

  # The state compartment and the behaviours of a bean (see
  # `SdmapUml.Layout.Box`): "state" is [y, height]; "behaviours" has the
  # frame round many of them ([x, y, w, h, title line]) or null, where
  # their units lie in the box ([x, y, scale]), and each one as [x, y, w,
  # h, first name line, kind, further name lines, ports]. Other boxes
  # leave the keys out.
  defp with_behaviours(json, %Box{} = b, ctx) do
    json
    |> with_state(b.state)
    |> with_behaviour_boxes(b.behaviours, ctx)
    |> with_regions(b, ctx)
  end

  defp with_state(json, nil), do: json
  defp with_state(json, state), do: Map.put(json, "state", [state.y, state.h])

  defp with_behaviour_boxes(json, nil, _ctx), do: json

  defp with_behaviour_boxes(json, bs, ctx) do
    frame = bs.frame

    json
    |> Map.put("behaviours", %{
      "frame" => frame && [frame.x, frame.y, frame.w, frame.h, line_json(frame.title, %{})],
      "inner" => [bs.inner.x, bs.inner.y, bs.inner.scale],
      "items" =>
        Enum.map(
          bs.items,
          &[
            &1.x,
            &1.y,
            &1.w,
            &1.h,
            line_json(&1.line, ctx.numbers),
            Atom.to_string(&1.kind),
            Enum.map(&1.continued, fn l -> line_json(l, ctx.numbers) end),
            ports_json(Map.get(&1, :ports))
          ]
        )
    })
  end

  # The regions beside a bean (see `SdmapUml.Layout.Box`): "frame" is [x, w]
  # of the bean between them; "regions" has "left" and "right", each
  # [x, y, w, h, title, contracts] or null, a contract as [x, y, w, h,
  # element number, name, technology, shape, category, start, deep, the
  # indexes of the behaviours that use it, back (1 for a response that
  # goes back to the caller), the file of the structure it carries (see
  # structures) or null].
  defp with_regions(json, %Box{regions: nil}, _ctx), do: json

  defp with_regions(json, %Box{regions: regions, frame: frame}, ctx) do
    region = fn
      nil ->
        nil

      r ->
        [
          r.x,
          r.y,
          r.w,
          r.h,
          r.title,
          for c <- r.items do
            [
              c.x,
              c.y,
              c.w,
              c.h,
              ctx.numbers[c.element],
              c.name,
              c.technology,
              c.shape,
              c.category,
              if(c.start, do: 1, else: 0),
              if(c.deep, do: 1, else: 0),
              c.users,
              if(c.back, do: 1, else: 0),
              c.structure && ctx.structures[c.structure]
            ]
          end
        ]
    end

    json
    |> Map.put("frame", [frame.x, frame.w])
    |> Map.put("regions", %{"left" => region.(regions.left), "right" => region.(regions.right)})
  end

  # The ports of a behaviour: [side, index of the contract in its region,
  # y] each, "in" on the left, "out" on the right, and a fourth field 1 if
  # the contract's line runs over the bus of that side into one shared
  # port.
  defp ports_json(nil), do: []

  defp ports_json(ports) do
    for {side, list} <- [{"in", ports.in}, {"out", ports.out}],
        p <- list,
        do: if(p.bus, do: [side, p.index, p.y, 1], else: [side, p.index, p.y])
  end

  # Root components have ports, and their parts where delegations end
  # (`inner`, without a label); other boxes leave the key out.
  defp with_ports(json, [], _ctx), do: json

  defp with_ports(json, ports, ctx) do
    Map.put(
      json,
      "ports",
      for p <- ports do
        %{
          "kind" => Atom.to_string(p.kind),
          "h" => ctx.hashes[p.node],
          "at" => [p.x, p.y],
          "circle" => [p.cx, p.cy, p.r],
          "layers" => p.layers
        }
        |> put_if("label", p.label, p.label && line_json(p.label, ctx.numbers))
        |> put_if("secondary", p.secondary, 1)
        |> put_if("inner", p.inner, 1)
        |> put_if("bean", p.bean, 1)
        |> put_if("note", p.note, p.note && line_json(p.note, ctx.numbers))
        |> put_if("card", p.card, p.card && [p.card.x, p.card.y, p.card.w, p.card.h])
        |> put_if("share", p.share, p.share && line_json(p.share, ctx.numbers))
        |> put_if("scale", p.scale != 1, p.scale)
      end
    )
  end

  defp line_json(%Line{} = l, numbers),
    do: [
      l.x,
      l.y,
      l.width,
      l.text,
      Atom.to_string(l.style),
      l.full,
      l.element && numbers[l.element]
    ]

  # A secondary delegation (see `SdmapUml.Layout.Path`) has a 1 at the end.
  # A line between parts with zoom levels has a 0 there, then its levels
  # `[first, last]`, 1 if it is `single`, and its `split` if it has one;
  # a line with the card of its event then has that card (see
  # `card_json/2`). Any other line with a card has a 2, three nulls and
  # the card.
  defp path_json(%Path{} = p, hashes) do
    [
      hashes[p.from],
      hashes[p.to],
      Atom.to_string(p.kind),
      if(p.heuristic, do: 1, else: 0),
      Enum.flat_map(p.points, &Tuple.to_list/1),
      p.label && line_json(p.label, %{})
    ] ++ path_tail(p)
  end

  defp path_tail(%Path{levels: {_, _} = levels} = p) do
    split = p.split && Tuple.to_list(p.split)

    [0, Tuple.to_list(levels), if(p.single, do: 1, else: 0)] ++
      if(p.card || split, do: [split], else: [])
  end

  defp path_tail(%Path{secondary: true}), do: [1]
  # Any other line with the card of its event.
  defp path_tail(%Path{card: %{}}), do: [2, nil, nil, nil]
  defp path_tail(_path), do: []

  # The card of a line's event: [x, y, w, h, scale, its place in the
  # diagram's "boxes"].
  defp card_json(%{x: x, y: y, w: w, h: h, scale: scale}, n), do: [x, y, w, h, scale, n]

  defp put_if(map, _key, falsy, _value) when falsy in [nil, false], do: map
  defp put_if(map, key, _truthy, value), do: Map.put(map, key, value)

  # An edge of a diagram laid out as a grid, drawn only for a selected box.
  defp relation_json(%Path{} = p, hashes),
    do: [hashes[p.from], hashes[p.to], Atom.to_string(p.kind), if(p.heuristic, do: 1, else: 0)]

  # Details and links of the elements of these boxes, of their member
  # lines and of the contracts beside them, by element number, and of the
  # helpers that the flows of their behaviours follow.
  defp elements(boxes, ctx) do
    ids =
      Enum.flat_map(boxes, fn b ->
        if(b.element, do: [b.element], else: []) ++
          for(%Line{element: e} <- member_lines(b), e != nil, do: e) ++
          region_elements(b) ++ serving(b, ctx)
      end)

    for id <- ids, n = ctx.numbers[id], n != nil, into: %{} do
      {Integer.to_string(n), element_json(id, n, ctx)}
    end
  end

  defp element_json(id, n, ctx) do
    e = ctx.by_id[id]

    %{
      "type" => e.type,
      "name" => e.name,
      "key" => e.key,
      "layers" => e.layers,
      "attributes" => Map.drop(e.attributes, SdmapSpec.internal_attributes()),
      "links" => Map.get(ctx.links, n, [])
    }
    |> with_calls(Map.get(ctx.calls, id, []), class_number(e, ctx.numbers))
    |> with_calls_on(Map.get(ctx.calls_on, id))
    |> with_signature(e, ctx.structures)
    |> with_aspects(e, Map.get(ctx.calls, id, []), ctx)
    |> with_entries(Map.get(ctx.entries, id, []))
    |> with_similar(Map.get(ctx.similar, id, []), ctx.numbers)
    |> put_if("joins", ctx.joins[id], ctx.joins[id])
  end

  # For each class or data type that the structure of a method or of a
  # data type shows (other than at its top), the ids of those methods and
  # data types, sorted.
  defp used_in(numbers, by_id, resolve, structures) do
    of_methods =
      for {"method:" <> method, {_, {s, _, _}}} <- structures,
          node <- s.nodes,
          node.element != nil and node.element != method,
          do: {node.element, method}

    of_types =
      for {id, _} <- numbers,
          %SdmapSdk.Element{type: "data_type"} = e <- [by_id[id]],
          s = SdmapUml.Structure.of(e, resolve),
          s != nil,
          node <- s.nodes,
          node.element != nil and node.element != id,
          do: {node.element, id}

    (of_methods ++ of_types)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, users} -> {id, users |> Enum.uniq() |> Enum.sort()} end)
  end

  # The numbers of the elements that have a file of their data flow
  # (`uml/e/<number>.js`), sorted.
  defp element_numbers(lineage, used_in, numbers) do
    (Map.keys(lineage) ++ Map.keys(used_in))
    |> Enum.map(&numbers[&1])
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The file of an element's data flow: the element itself (the page may
  # not have loaded the diagram that holds it), its producers and
  # consumers (see `SdmapWebmap.Lineage`) as `[link, entry, chain]`, a
  # `reads` item with `[direct?, via]` as a fourth, and the structures it
  # is used in. Each element named is `[number, label]`,
  # the number `nil` for one the output does not show.
  defp element_flow(id, flow, used_in, ctx) do
    ref = fn other -> [ctx.numbers[other], label_of(ctx.by_id[other])] end

    item = fn i ->
      [i.link, i.entry && ref.(i.entry), Enum.map(i.chain, ref)] ++
        if i.access, do: [[i.access.direct, i.access.via]], else: []
    end

    flow = flow || %{produced: [], consumed: [], truncated: false}

    %{
      "element" => element_json(id, ctx.numbers[id], ctx),
      "produced" => Enum.map(flow.produced, item),
      "consumed" => Enum.map(flow.consumed, item),
      "truncated" => flow.truncated,
      "used_in" => Enum.map(used_in, ref)
    }
  end

  defp label_of(nil), do: "…"
  defp label_of(%SdmapSdk.Element{} = e), do: SdmapUml.Signature.label(e)

  defp generated_code?(%SdmapSdk.Element{attributes: %{"setup" => %{"kind" => "descriptors"}}}),
    do: true

  defp generated_code?(_element), do: false

  # The elements that generated code hides without standing for them
  # itself: the nested classes and members of its classes.
  defp unlisted(shadows, links, by_id) do
    represented = for %{type: "represents", to: to} <- links, into: MapSet.new(), do: to

    for {id, by} <- shadows,
        generated_code?(by_id[by]),
        not MapSet.member?(represented, id),
        into: MapSet.new(),
        do: id
  end

  # The shown elements in number order: [name, type, key, path, member?],
  # with each distinct path of box files listed once, and the numbers of
  # the `unlisted` ones (see `unlisted/3`) in order.
  defp search(by_id, numbers, locations, unlisted) do
    entries = numbers |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))
    paths = entries |> Enum.map(&elem(locations[&1], 0)) |> Enum.uniq()
    path_index = paths |> Enum.with_index() |> Map.new()

    %{
      "paths" => paths,
      "entries" =>
        for id <- entries do
          e = by_id[id]
          {path, member} = locations[id]
          [e.name, e.type, e.key, path_index[path], member]
        end,
      "unlisted" => for(id <- entries, MapSet.member?(unlisted, id), do: numbers[id])
    }
  end
end
