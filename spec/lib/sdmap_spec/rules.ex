# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.Rules do
  @moduledoc """
  The rules of the specification that the JSON Schemas cannot express.

  The functions expect documents that already match their schema.

  **Map**

    * `sources` are sorted by `id`, without duplicates.
    * `analyzers` are sorted by `type`, without duplicates.
    * `elements` are sorted by `id`, without duplicates.
    * Each element's `source` names a source of the map.
    * Each element's `parent` is `null` or the `id` of another element, and
      following parents never leads in a circle.
    * Each element's `layers` are sorted.
    * `links` are sorted by `from`, then `type`, then `to`, without
      duplicates, and both ends are elements of the map.
    * A `represents` link joins two different elements; an element is the
      `to` of at most one `represents` link, except a `template` or
      `resource_file`, which each `area` (the fragments of its document)
      may represent, and following `represents` links from an element to
      the element that represents it never leads in a circle.
    * A contract element (see `SdmapSpec.Contract`) has a `contract`
      attribute whose `concept` is the concept of its type and whose `id`
      is the contract id of its concept, technology, namespace and
      address. Its namespace is not `-`.
    * A realization link (`exposes`, `requests`, `listens`, `publishes`,
      `reads`, `writes`, `handles`, `requires`, `provides`) leads from an
      element that is not a contract to a contract of the link's concept.
    * A `binds` link leads from a `config_property` to a `config_source`.
    * A `depends_on` link leads from an `artifact` or a `library` to an
      `artifact` or a `library`.
    * A `maps` link leads from a `unit` to a `dataset`; its `fields`, if
      given, are sorted by `field`, then `column`.
    * A `reads_resource` link leads from a `function` or a `unit` to a
      `resource_file`.
    * A `copies` link leads from a `unit` to a `unit`; its `fields` are
      sorted by `from`, `to`, then `via`, and its `methods` are sorted.
    * A `derives` link leads from a `unit` to a `unit`; its `fields` are
      sorted by `field`, `path`, then `expression`.
    * The `via` of a `reads` link, if given, is sorted by `entity`, then
      `path`.
    * The `lifecycle` of a `reads` or `writes` link, if given, is sorted
      by `entity`, each once, and the `events` of each are sorted.
    * The `entities` of a `reads` or `writes` link, if given, are sorted,
      each once.
    * The `clients` of a `requests` or `publishes` link, if given, are
      sorted, each once.
    * The `beans` of an `exposes`, `listens` or `handles` link, if given,
      are sorted, each once.
    * A `carries` link leads from an `operation` to a `data_type`, with a
      `role`, from a `dataset` to a `data_type`, without attributes, or
      from an `interaction` to a `unit` or `data_type`, with `input` or
      `output` (sorted field paths) and no `role`.
    * A `matches` link leads from a contract to a contract with a greater
      id, of the same technology and namespace, and of the same concept or
      one `data` and one `trigger`; the two do not have the same contract
      id. With `basis: namespace`, one has an unknown namespace and the
      other a known one, both have the same address, and their technology
      allows it (`SdmapSpec.Contract.open_namespace?/1`).
    * An `intercepts` link leads from a `function` or `component` to a
      `function`, `artifact`, `library`, `namespace`, `unit` or `component`,
      or to a contract other than a `config_source`; it has a `side` if
      and only if it leads to a contract, an `event` only with
      `mechanism: callback` (one name, or a sorted list of names without
      duplicates), and a `scope` that names `represented_by` (at
      least one attribute; only when it leads to an `artifact`, `library`
      or `namespace`), `methods` (at least one rule, with sorted access
      lists; also when it leads to a `unit`) or `objects` (sorted; only
      when it leads to a `function`).
    * The `concerns` of an element's `aspect` attribute are sorted.
    * An `offers` link leads from a `screen`, `area`, `ui_element` or
      `function`; an `includes` link from a `screen` or `area` to an `area`,
      and following `includes` links never leads in a circle; a
      `leads_to` link from an `interaction` to a `screen` or `area`, with
      `outcomes` that are sorted and named in the interaction's
      `outcomes`; a `presents` link from a `screen`, `area` or
      `ui_element` to a `unit` or `data_type`, with sorted `shows` and
      `edits`.
    * The `outcomes` of an interaction are sorted by `name`, and the
      `feedback` of each by `kind`, `side`, `key`, then `text`.
    * Only a `screen`, `area` or `ui_element` has the attributes `ui` and
      `embedded_code`, and only a `screen` or `area` has `diagnostics`.
      `embedded_code` is sorted by `path`, `offset` and `kind`;
      `diagnostics` by `path`, `line`, `column`, `code`, `analyzer`, then
      `detail`. The `source_order` of the `ui` attributes of the children
      of one element are `0`, `1`, `2`, … without gaps or repeats.
    * An `overrides` or `implements` link leads from a `function` to another
      `function`; its `via`, if given, is sorted. Only an `implements` link
      may be a lambda's (`lambda: true`), and then has no `via`.
    * `inferencers` are sorted by `type`, without duplicates.
    * `inferences` are sorted by `id`, without duplicates; each `id` is the
      inference id of its `kind`, `elements` and `method`
      (`SdmapSpec.Id.inference_id/3`), and its `elements` are sorted and are
      elements of the map, two for a `similar` or `match` estimate.
    * In a `control_flow` attribute, the `from` and `to` of each edge and
      the `nodes` and `handler` of each region are numbers of its nodes;
      edges are sorted by `from`, `to` and `guard` without duplicates, and
      a region's `nodes` are sorted without duplicates, and so are the
      nodes of each copy in `cleanups`. The `runs` of a node is the number
      of one too.
    * An element with a `steps` attribute has a `control_flow`; the `nodes`
      of each step are numbers of its nodes, sorted without duplicates, and
      a `head` and the numbers in `parts`, but for `chosen_by`, are among
      them. Steps are sorted by `nodes`, and two of them share no node
      unless one has all nodes of the other.

  **Snapshot manifest**

    * `sources` are sorted by `id`, without duplicates.
    * Each source's `items` are sorted by `key`, without duplicates.

  **Configuration**

    * Source `id`s, analyzer `type`s, inferencer `type`s, dialect
      `type`s, output `path`s and view `name`s are unique.
    * No output path equals the snapshot path or contains it, and the
      snapshot path does not contain an output path.
    * The same holds between the `cache` path, if given, and the snapshot
      path and every output path.

  Sorting compares strings by their UTF-8 bytes.
  """

  alias SdmapSpec.Rules.Ui

  @doc "Checks the rules for a document of the given kind."
  @spec check(SdmapSpec.kind(), map()) :: :ok | {:error, [SdmapSpec.error()]}
  def check(kind, document) do
    case kind |> errors(document) |> Enum.sort() do
      [] -> :ok
      errors -> {:error, errors}
    end
  end

  defp errors(:map, doc) do
    %{"sources" => sources, "elements" => elements, "links" => links} = doc
    source_ids = MapSet.new(sources, & &1["id"])
    element_ids = MapSet.new(elements, & &1["id"])
    parents = Map.new(elements, &{&1["id"], &1["parent"]})

    element_errors =
      for {element, index} <- Enum.with_index(elements),
          error <- element_errors(element, "/elements/#{index}", source_ids, element_ids, parents),
          do: error

    link_errors =
      for {link, index} <- Enum.with_index(links),
          {field, id} <- [{"from", link["from"]}, {"to", link["to"]}],
          not MapSet.member?(element_ids, id),
          do: {"/links/#{index}/#{field}", "must be the id of an element of the map"}

    sorted(sources, "/sources", & &1["id"]) ++
      sorted(doc["analyzers"], "/analyzers", & &1["type"]) ++
      sorted(elements, "/elements", & &1["id"]) ++
      sorted(links, "/links", &{&1["from"], &1["type"], &1["to"]}) ++
      element_errors ++
      link_errors ++
      represents_errors(links, Map.new(elements, &{&1["id"], &1["type"]})) ++
      contract_errors(elements) ++
      realization_errors(elements, links) ++
      typed_errors(elements, links, "binds", "config_property", "config_source") ++
      depends_on_errors(elements, links) ++
      typed_errors(elements, links, "maps", "unit", "dataset") ++
      typed_errors(elements, links, "reads_resource", ["function", "unit"], "resource_file") ++
      typed_errors(elements, links, "copies", "unit", "unit") ++
      typed_errors(elements, links, "derives", "unit", "unit") ++
      matches_errors(elements, links) ++
      intercepts_errors(elements, links) ++
      aspect_errors(elements) ++
      graph_errors(elements) ++
      Ui.errors(elements, links) ++
      typed_errors(elements, links, "overrides", "function", "function") ++
      typed_errors(elements, links, "implements", "function", "function") ++
      overrides_errors(links) ++
      lines_errors(links) ++
      calls_errors(links) ++
      field_pair_errors(links) ++
      lifecycle_errors(links) ++
      entities_errors(links) ++
      clients_errors(links) ++
      sorted(Map.get(doc, "inferencers", []), "/inferencers", & &1["type"]) ++
      inference_errors(Map.get(doc, "inferences", []), element_ids)
  end

  defp errors(:snapshot, %{"sources" => sources}) do
    item_errors =
      for {source, index} <- Enum.with_index(sources),
          error <- sorted(source["items"], "/sources/#{index}/items", & &1["key"]),
          do: error

    sorted(sources, "/sources", & &1["id"]) ++ item_errors
  end

  defp errors(:config, doc) do
    %{"sources" => sources, "outputs" => outputs} = doc

    cache = Map.get(doc, "cache")

    path_errors =
      for(
        {o, i} <- Enum.with_index(outputs),
        {other, name} <- [{doc["snapshot"], "snapshot"}, {cache, "cache"}],
        other && overlap?(o["path"], other),
        do: {"/outputs/#{i}/path", "must not overlap the #{name} path"}
      ) ++
        if(cache && overlap?(cache, doc["snapshot"]),
          do: [{"/cache", "must not overlap the snapshot path"}],
          else: []
        )

    unique(sources, "/sources", "id") ++
      unique(Map.get(doc, "analyzers", []), "/analyzers", "type") ++
      unique(Map.get(doc, "inferencers", []), "/inferencers", "type") ++
      unique(Map.get(doc, "dialects", []), "/dialects", "type") ++
      unique(outputs, "/outputs", "path") ++
      unique(Map.get(doc, "views", []), "/views", "name") ++ path_errors
  end

  defp contract_errors(elements) do
    for {element, index} <- Enum.with_index(elements),
        concept = SdmapSpec.Contract.concept(element["type"]),
        concept != nil,
        c = element["attributes"]["contract"],
        error <- contract_error(c, concept),
        do: {"/elements/#{index}/attributes/contract", error}
  end

  defp contract_error(c, concept) do
    %{"concept" => k, "technology" => t, "namespace" => ns, "address" => a, "id" => id} = c

    cond do
      k != concept -> ["concept must be #{concept} for this element type"]
      ns == "-" -> ["namespace must be null when it is unknown, not -"]
      id != SdmapSpec.Contract.id(k, t, ns, a) -> ["id must be the contract id"]
      true -> []
    end
  end

  defp realization_errors(elements, links) do
    types = Map.new(elements, &{&1["id"], &1["type"]})
    realizations = SdmapSpec.Contract.realization_links()

    for {link, index} <- Enum.with_index(links),
        {concept, _role} <- [Map.get(realizations, link["type"])],
        error <- realization_error(types[link["from"]], types[link["to"]], concept),
        do: {"/links/#{index}", error}
  end

  defp realization_error(nil, _to, _concept), do: []
  defp realization_error(_from, nil, _concept), do: []

  defp realization_error(from, to, concept) do
    cond do
      SdmapSpec.Contract.concept(from) != nil ->
        ["must lead from an element that is not a contract"]

      SdmapSpec.Contract.concept(to) != concept ->
        ["must lead to a contract of the concept #{concept}"]

      true ->
        []
    end
  end

  # A link type that joins elements of one type to elements of another.
  defp overrides_errors(links) do
    for {%{"type" => type} = link, index} <- Enum.with_index(links),
        type in ["overrides", "implements"],
        error <- overrides_error(link, "/links/#{index}"),
        do: error
  end

  defp overrides_error(%{"from" => id, "to" => id}, path),
    do: [{path <> "/to", "must not be the function that links to it"}]

  defp overrides_error(%{"type" => "overrides", "attributes" => %{"lambda" => _}}, path),
    do: [{path <> "/attributes/lambda", "is only for implements links"}]

  defp overrides_error(%{"attributes" => %{"lambda" => _, "via" => _}}, path),
    do: [{path <> "/attributes/via", "must not be given for a lambda"}]

  defp overrides_error(%{"attributes" => %{"via" => via}}, path) when is_list(via) do
    if via == Enum.sort(via), do: [], else: [{path <> "/attributes/via", "must be sorted"}]
  end

  defp overrides_error(_link, _path), do: []

  # The source lines of a contract use, in the order of the code, and the
  # calls of each method that serves an entry, by id.
  defp lines_errors(links) do
    for {link, index} <- Enum.with_index(links),
        {path, list} <- sorted_lists(link) ++ beans(link),
        is_list(list),
        list != Enum.sort(list),
        do: {"/links/#{index}/attributes/#{path}", "must be sorted"}
  end

  defp sorted_lists(%{"type" => type, "attributes" => %{"lines" => lines}})
       when type in ["requests", "publishes"],
       do: [{"lines", lines}]

  defp sorted_lists(%{"type" => type, "attributes" => %{"calls" => calls}})
       when type in ["exposes", "listens", "handles"] and is_map(calls),
       do: for({id, list} <- Enum.sort(calls), id?(id), do: {"calls/#{id}", list})

  defp sorted_lists(_link), do: []

  # The classes of the objects an entry is called on.
  defp beans(%{"type" => type, "attributes" => %{"beans" => beans}})
       when type in ["exposes", "listens", "handles"],
       do: [{"beans", beans}]

  defp beans(_link), do: []

  # The calls of an entry link are keyed by the ids of methods.
  defp calls_errors(links) do
    for {%{"type" => type, "attributes" => %{"calls" => calls}}, index} <- Enum.with_index(links),
        type in ["exposes", "listens", "handles"] and is_map(calls),
        not Enum.all?(Map.keys(calls), &id?/1),
        do: {"/links/#{index}/attributes/calls", "must have ids as keys"}
  end

  defp id?(key), do: String.match?(key, ~r/^[0-9a-f]{64}$/)

  defp inference_errors(inferences, element_ids) do
    sorted(inferences, "/inferences", & &1["id"]) ++
      for {inference, index} <- Enum.with_index(inferences),
          error <- inference_errors(inference, "/inferences/#{index}", element_ids),
          do: error
  end

  defp inference_errors(inference, path, element_ids) do
    %{"kind" => kind, "elements" => elements, "method" => method, "id" => id} = inference

    id_errors =
      if id == SdmapSpec.Id.inference_id(kind, elements, method),
        do: [],
        else: [{path <> "/id", "must be the inference id of kind, elements and method"}]

    order_errors =
      cond do
        kind in ["similar", "match"] and length(elements) != 2 ->
          [{path <> "/elements", "must name two elements for a #{kind} estimate"}]

        elements != Enum.sort(elements) ->
          [{path <> "/elements", "must be sorted"}]

        true ->
          []
      end

    element_errors =
      for {element, i} <- Enum.with_index(elements),
          not MapSet.member?(element_ids, element),
          do: {"#{path}/elements/#{i}", "must be the id of an element of the map"}

    id_errors ++ order_errors ++ element_errors
  end

  # The field pairs of `maps`, `copies` and `derives` links, the methods
  # of `copies` links and the `via` of `reads` links are sorted, so that
  # equal maps are equal bytes.
  defp field_pair_errors(links) do
    for {link, index} <- Enum.with_index(links),
        {key, sort_key} <- pair_lists(link["type"]),
        list = get_in(link, ["attributes", key]),
        is_list(list),
        list != Enum.sort_by(list, sort_key),
        do: {"/links/#{index}/attributes/#{key}", "must be sorted"}
  end

  defp pair_lists("maps"), do: [{"fields", &pair_sort_key(&1, ["field", "column"])}]

  defp pair_lists("copies"),
    do: [{"fields", &pair_sort_key(&1, ["from", "to", "via"])}, {"methods", & &1}]

  defp pair_lists("derives"),
    do: [{"fields", &pair_sort_key(&1, ["field", "path", "expression"])}]

  defp pair_lists(type) when type in ["reads", "writes"],
    do: [{"via", &pair_sort_key(&1, ["entity", "path"])}]

  defp pair_lists("carries"), do: [{"input", & &1}, {"output", & &1}]
  defp pair_lists("presents"), do: [{"edits", & &1}, {"errors", & &1}, {"shows", & &1}]

  defp pair_lists(_type), do: []

  # The `lifecycle` of a `reads` or `writes` link: sorted by entity, each
  # once, with sorted events.
  defp lifecycle_errors(links) do
    for {%{"type" => type, "attributes" => %{"lifecycle" => list}}, index} <-
          Enum.with_index(links),
        type in ["reads", "writes"],
        is_list(list),
        not lifecycle_sorted?(list),
        do:
          {"/links/#{index}/attributes/lifecycle",
           "must be sorted by entity, each once, with sorted events"}
  end

  # The lists of the attribute `graph`: properties by name, each once, the
  # identifier, and the ends of a relationship.
  defp graph_errors(elements) do
    for {%{"attributes" => %{"graph" => graph}}, index} when is_map(graph) <-
          Enum.with_index(elements),
        {key, sort_key} <- [
          {"properties", &pair_sort_key(&1, ["name"])},
          {"identifier", & &1},
          {"ends", &pair_sort_key(&1, ["from", "to"])}
        ],
        list = graph[key],
        is_list(list),
        keys = Enum.map(list, sort_key),
        keys != keys |> Enum.uniq() |> Enum.sort(),
        do: {"/elements/#{index}/attributes/graph/#{key}", "must be sorted, each once"}
  end

  defp entities_errors(links) do
    for {%{"type" => type, "attributes" => %{"entities" => list}}, index} <-
          Enum.with_index(links),
        type in ["reads", "writes"],
        is_list(list),
        list != list |> Enum.uniq() |> Enum.sort(),
        do: {"/links/#{index}/attributes/entities", "must be sorted, each once"}
  end

  defp clients_errors(links) do
    for {%{"type" => type, "attributes" => %{"clients" => list}}, index} <-
          Enum.with_index(links),
        type in ["requests", "publishes"],
        is_list(list),
        list != list |> Enum.uniq() |> Enum.sort(),
        do: {"/links/#{index}/attributes/clients", "must be sorted, each once"}
  end

  defp lifecycle_sorted?(list) do
    entities = Enum.map(list, &(is_map(&1) && &1["entity"]))

    entities == entities |> Enum.uniq() |> Enum.sort() and
      Enum.all?(list, fn
        %{"events" => events} when is_list(events) -> events == Enum.sort(events)
        _ -> true
      end)
  end

  defp pair_sort_key(pair, keys) when is_map(pair), do: Enum.map(keys, &(pair[&1] || ""))
  defp pair_sort_key(pair, _keys), do: pair

  defp matches_errors(elements, links) do
    contracts =
      for e <- elements,
          SdmapSpec.Contract.concept(e["type"]) != nil,
          into: %{},
          do: {e["id"], e["attributes"]["contract"]}

    for {%{"type" => "matches"} = link, index} <- Enum.with_index(links),
        from = Map.get(contracts, link["from"], :none),
        to = Map.get(contracts, link["to"], :none),
        error <- matches_error(link, from, to),
        do: {"/links/#{index}", error}
  end

  defp matches_error(_link, :none, _to), do: ["must lead from a contract to a contract"]
  defp matches_error(_link, _from, :none), do: ["must lead from a contract to a contract"]

  defp matches_error(link, from, to) do
    cond do
      link["from"] >= link["to"] ->
        ["must lead from the contract with the smaller id"]

      namespace_error(link, from, to) != [] ->
        namespace_error(link, from, to)

      from["concept"] != to["concept"] and
          Enum.sort([from["concept"], to["concept"]]) != ["data", "trigger"] ->
        ["must join contracts of the same concept, or data and trigger"]

      from["id"] == to["id"] ->
        ["must not join contracts with the same contract id"]

      true ->
        []
    end
  end

  defp namespace_error(_link, %{"technology" => a}, %{"technology" => b}) when a != b,
    do: ["must join contracts of the same technology and namespace"]

  defp namespace_error(%{"attributes" => %{"basis" => "namespace"}}, from, to),
    do: namespace_basis_error(from, to)

  defp namespace_error(_link, from, to) do
    if from["namespace"] == to["namespace"],
      do: [],
      else: ["must join contracts of the same technology and namespace"]
  end

  # By `basis: namespace`: a contract of unknown namespace and one of a
  # known namespace with the same address, of a technology that allows it.
  defp namespace_basis_error(from, to) do
    cond do
      not SdmapSpec.Contract.open_namespace?(from["technology"]) ->
        ["joins contracts of different namespaces only if their technology allows it"]

      Enum.count([from["namespace"], to["namespace"]], &is_nil/1) != 1 ->
        [
          "by basis namespace must join a contract of unknown namespace and one of a known namespace"
        ]

      from["address"] != to["address"] ->
        ["by basis namespace must join contracts with the same address"]

      true ->
        []
    end
  end

  # Links of `type` that lead from another type than `from_type` (one
  # type or a list of them) or to another type than `to_type`.
  defp typed_errors(elements, links, type, from_type, to_type) do
    types = Map.new(elements, &{&1["id"], &1["type"]})
    from_types = List.wrap(from_type)
    froms = Enum.map_join(from_types, " or ", &article/1)

    for {%{"type" => ^type} = link, index} <- Enum.with_index(links),
        from = types[link["from"]],
        to = types[link["to"]],
        from != nil and to != nil,
        from not in from_types or to != to_type,
        do: {"/links/#{index}", "must lead from #{froms} to #{article(to_type)}"}
  end

  defp depends_on_errors(elements, links) do
    types = Map.new(elements, &{&1["id"], &1["type"]})

    for {%{"type" => "depends_on"} = link, index} <- Enum.with_index(links),
        ends = Enum.reject([types[link["from"]], types[link["to"]]], &is_nil/1),
        Enum.any?(ends, &(&1 not in ["artifact", "library"])),
        do:
          {"/links/#{index}",
           "must lead from an artifact or a library to an artifact or a library"}
  end

  @intercepts_from ~w(function component)
  @intercepts_to ~w(function artifact library namespace unit component operation channel dataset trigger)
  @contract_types ~w(operation channel dataset trigger)
  @scopes [
    {"represented_by", {~w(artifact library namespace), "an artifact, a library or a namespace"}},
    {"methods",
     {~w(artifact library namespace unit), "an artifact, a library, a namespace or a unit"}},
    {"objects", {~w(function), "a function"}}
  ]

  defp intercepts_errors(elements, links) do
    types = Map.new(elements, &{&1["id"], &1["type"]})

    for {%{"type" => "intercepts"} = link, index} <- Enum.with_index(links),
        from = types[link["from"]],
        to = types[link["to"]],
        from != nil and to != nil,
        error <- intercepts_link_errors(from, to, link["attributes"]),
        do: {"/links/#{index}", error}
  end

  defp intercepts_link_errors(from, to, attributes) do
    side? = Map.has_key?(attributes, "side")
    contract? = to in @contract_types

    [
      from not in @intercepts_from && "must lead from a function or a component",
      to not in @intercepts_to &&
        "must lead to a function, an artifact, a library, a namespace, a unit, a component or a contract other than a config_source",
      (contract? and not side?) && "must have a side when it leads to a contract",
      (side? and not contract?) && "must have a side only when it leads to a contract",
      (Map.has_key?(attributes, "event") and attributes["mechanism"] != "callback") &&
        "must have an event only with mechanism callback",
      event_error(attributes["event"]),
      scope_error(to, attributes["scope"])
    ]
    |> Enum.filter(&is_binary/1)
  end

  defp event_error(events) when is_list(events) do
    if events != events |> Enum.uniq() |> Enum.sort(),
      do: "must sort the events in event without duplicates"
  end

  defp event_error(_event), do: nil

  defp scope_error(_to, nil), do: nil

  defp scope_error(to, scope) do
    if Enum.all?(@scopes, fn {key, _} -> scope[key] == nil end),
      do: "must name scope.represented_by, scope.methods or scope.objects",
      else: scope_place_error(to, scope) || scope_value_error(scope)
  end

  defp scope_place_error(to, scope) do
    Enum.find_value(@scopes, fn {key, {types, places}} ->
      if scope[key] != nil and to not in types,
        do: "must have scope.#{key} only when it leads to #{places}"
    end)
  end

  defp scope_value_error(scope) do
    objects = scope["objects"] || []

    represented_by_error(scope["represented_by"]) || methods_error(scope["methods"]) ||
      if(objects != Enum.sort(objects), do: "must sort scope.objects")
  end

  defp represented_by_error(r) when is_map(r) and map_size(r) == 0,
    do: "must name at least one attribute in scope.represented_by"

  defp represented_by_error(_r), do: nil

  defp methods_error(nil), do: nil
  defp methods_error(methods) when map_size(methods) == 0, do: "must name a rule in scope.methods"

  defp methods_error(methods),
    do: Enum.find_value(~w(access_any access_none), &access_error(&1, methods[&1]))

  defp access_error(_key, nil), do: nil
  defp access_error(key, []), do: "must name at least one value in scope.methods.#{key}"

  defp access_error(key, list) do
    if list != list |> Enum.uniq() |> Enum.sort(),
      do: "must sort scope.methods.#{key} without duplicates"
  end

  defp aspect_errors(elements) do
    for {%{"attributes" => %{"aspect" => %{"concerns" => concerns}}}, index} <-
          Enum.with_index(elements),
        concerns != Enum.sort(concerns),
        do: {"/elements/#{index}/attributes/aspect/concerns", "must be sorted"}
  end

  defp article("unit"), do: "a unit"
  defp article(<<vowel, _::binary>> = type) when vowel in ~c"aeiou", do: "an " <> type
  defp article(type), do: "a " <> type

  defp represents_errors(links, types) do
    represents =
      for {%{"type" => "represents"} = link, index} <- Enum.with_index(links),
          do: {link, "/links/#{index}"}

    # The fragments of a document all stand for its file.
    fragment? = fn {link, _} ->
      types[link["from"]] == "area" and types[link["to"]] in ["template", "resource_file"]
    end

    self_errors =
      for {%{"from" => id, "to" => id}, path} <- represents,
          do: {path <> "/to", "must not be the element that represents it"}

    twice_errors =
      represents
      |> Enum.reject(fragment?)
      |> Enum.group_by(fn {link, _} -> link["to"] end, fn {_, path} -> path end)
      |> Enum.flat_map(fn {_to, paths} ->
        for path <- paths |> Enum.sort_by(&link_index/1) |> tl(),
            do: {path <> "/to", "is already represented by another element"}
      end)

    # Each element's representer, by the first link that names it.
    representer =
      represents
      |> Enum.reverse()
      |> Map.new(fn {link, _} -> {link["to"], link["from"]} end)

    cycle_errors =
      for {%{"from" => from, "to" => to}, path} <- represents,
          from != to,
          in_cycle?(to, representer),
          do: {path <> "/from", "represents an element that it is represented by, in a circle"}

    self_errors ++ twice_errors ++ cycle_errors
  end

  # Whether following representers from `id` leads back to it. Every
  # element has at most one representer here, so a walk of at most as many
  # steps as there are representers settles it.
  defp in_cycle?(id, representer),
    do: in_cycle?(representer[id], id, representer, map_size(representer))

  defp in_cycle?(nil, _start, _representer, _steps), do: false
  defp in_cycle?(_id, _start, _representer, 0), do: false
  defp in_cycle?(start, start, _representer, _steps), do: true

  defp in_cycle?(id, start, representer, steps),
    do: in_cycle?(representer[id], start, representer, steps - 1)

  defp link_index("/links/" <> index), do: String.to_integer(index)

  defp element_errors(element, path, source_ids, element_ids, parents) do
    source =
      if MapSet.member?(source_ids, element["source"]),
        do: [],
        else: [{path <> "/source", "must be the id of a source of the map"}]

    layers =
      if element["layers"] == Enum.sort(element["layers"]),
        do: [],
        else: [{path <> "/layers", "must be sorted"}]

    parent =
      case element["parent"] do
        nil ->
          []

        id ->
          cond do
            not MapSet.member?(element_ids, id) ->
              [{path <> "/parent", "must be null or the id of an element of the map"}]

            cycle?(element["id"], parents) ->
              [{path <> "/parent", "must not lead in a circle"}]

            true ->
              []
          end
      end

    attributes = element["attributes"]

    source ++
      layers ++
      parent ++
      control_flow_errors(attributes["control_flow"], path) ++
      steps_errors(attributes["steps"], attributes["control_flow"], path)
  end

  defp steps_errors(nil, _flow, _path), do: []

  defp steps_errors(_steps, nil, path),
    do: [{path <> "/attributes/steps", "needs a control_flow"}]

  defp steps_errors(steps, flow, path) do
    path = path <> "/attributes/steps"
    count = length(flow["nodes"])
    sets = for {step, i} <- Enum.with_index(steps), do: {i, step, MapSet.new(step["nodes"])}

    each =
      for {i, step, set} <- sets,
          error <- step_errors(step, set, "#{path}/#{i}", count),
          do: error

    crossing =
      for {i, _, a} <- sets,
          Enum.any?(sets, fn {j, _, b} -> j < i and crossing?(a, b) end),
          do:
            {"#{path}/#{i}/nodes", "must contain or be apart from the nodes of every other step"}

    order = steps |> Enum.with_index() |> sorted(path, fn {step, i} -> {step["nodes"], i} end)
    each ++ crossing ++ order
  end

  defp step_errors(step, set, path, count) do
    nodes = node_list_errors(step["nodes"], path, &(&1 < count))

    head =
      if step["head"] == nil or MapSet.member?(set, step["head"]),
        do: [],
        else: [{path <> "/head", "must be one of the nodes"}]

    parts =
      for key <- ["parts", "operators"],
          {part, i} <- Enum.with_index(step[key] || []),
          not Enum.all?(part_numbers(part), &MapSet.member?(set, &1)),
          do: {"#{path}/#{key}/#{i}", "must name only nodes of the step"}

    nodes ++ head ++ parts
  end

  # The numbers of the nodes that a part of a creation or an operator of a
  # chain stands for.
  defp part_numbers(part) do
    own = for key <- ["node", "call", "head", "decision"], n = part[key], do: n
    inner = Enum.flat_map(part["branches"] || [], & &1["parts"]) ++ (part["body"] || [])
    own ++ (part["calls"] || []) ++ (part["nodes"] || []) ++ Enum.flat_map(inner, &part_numbers/1)
  end

  defp crossing?(a, b),
    do: not (MapSet.disjoint?(a, b) or MapSet.subset?(a, b) or MapSet.subset?(b, a))

  defp control_flow_errors(nil, _path), do: []

  defp control_flow_errors(flow, path) do
    path = path <> "/attributes/control_flow"
    count = length(flow["nodes"])
    node? = &(&1 < count)

    edges =
      for {edge, i} <- Enum.with_index(flow["edges"]),
          field <- ["from", "to"],
          not node?.(edge[field]),
          do: {"#{path}/edges/#{i}/#{field}", "must be the number of a node"}

    regions =
      for {region, i} <- Enum.with_index(flow["regions"]),
          error <- region_errors(region, "#{path}/regions/#{i}", node?),
          do: error

    cleanups =
      for {%{"copies" => copies}, i} <- Enum.with_index(flow["cleanups"] || []),
          nodes <- copies,
          error <- node_list_errors(nodes, "#{path}/cleanups/#{i}", node?),
          do: error

    runs =
      for {%{"runs" => at}, i} <- Enum.with_index(flow["nodes"]),
          not node?.(at),
          do: {"#{path}/nodes/#{i}/runs", "must be the number of a node"}

    edges ++
      regions ++
      cleanups ++
      runs ++
      sorted(flow["edges"], path <> "/edges", &{&1["from"], &1["to"], &1["guard"] || ""})
  end

  defp region_errors(region, path, node?) do
    handler =
      if node?.(region["handler"]),
        do: [],
        else: [{path <> "/handler", "must be the number of a node"}]

    handler ++ node_list_errors(region["nodes"], path, node?)
  end

  defp node_list_errors(nodes, path, node?) do
    cond do
      not Enum.all?(nodes, node?) -> [{path <> "/nodes", "must be numbers of nodes"}]
      nodes != nodes |> Enum.sort() |> Enum.dedup() -> [{path <> "/nodes", "must be sorted"}]
      true -> []
    end
  end

  # Follows parents from `id`. A chain longer than the number of elements
  # must contain a circle.
  defp cycle?(id, parents), do: cycle?(parents[id], id, parents, map_size(parents))

  defp cycle?(nil, _start, _parents, _budget), do: false
  defp cycle?(start, start, _parents, _budget), do: true
  defp cycle?(_id, _start, _parents, 0), do: true
  defp cycle?(id, start, parents, budget), do: cycle?(parents[id], start, parents, budget - 1)

  defp sorted(items, path, key_fun) do
    items
    |> Enum.map(key_fun)
    |> Enum.with_index()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn [{a, _}, {b, index}] ->
      cond do
        a < b -> []
        a == b -> [{"#{path}/#{index}", "duplicates the item before it"}]
        true -> [{"#{path}/#{index}", "is not sorted after the item before it"}]
      end
    end)
  end

  defp unique(items, path, field) do
    items
    |> Enum.with_index()
    |> Enum.group_by(fn {item, _} -> item[field] end, fn {_, index} -> index end)
    |> Enum.flat_map(fn {_value, [_first | dups]} ->
      for index <- dups, do: {"#{path}/#{index}/#{field}", "must be unique"}
    end)
  end

  defp overlap?(a, b) do
    a = normalize(a)
    b = normalize(b)
    a == b or String.starts_with?(a, b <> "/") or String.starts_with?(b, a <> "/")
  end

  defp normalize(path),
    do: path |> String.split("/", trim: true) |> Enum.reject(&(&1 == ".")) |> Enum.join("/")
end
