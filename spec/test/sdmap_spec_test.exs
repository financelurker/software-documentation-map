# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpecTest do
  use ExUnit.Case, async: true

  @examples Path.expand("../examples", __DIR__)

  defp example(kind), do: @examples |> Path.join("#{kind}.json") |> File.read!() |> JSON.decode!()

  test "the schemas are drafts 2020-12 of spec version 0.1.0" do
    for kind <- SdmapSpec.kinds() do
      schema = SdmapSpec.schema(kind)
      assert schema["$schema"] == "https://json-schema.org/draft/2020-12/schema"
      assert schema["$id"] =~ "/schemas/0.1/#{kind}.schema.json"
    end

    assert SdmapSpec.version() == "0.1.0"
  end

  test "the examples are valid and canonically encoded" do
    for kind <- SdmapSpec.kinds() do
      source = File.read!(Path.join(@examples, "#{kind}.json"))
      doc = JSON.decode!(source)

      assert SdmapSpec.validate(kind, doc) == :ok,
             "#{kind}: #{inspect(SdmapSpec.validate(kind, doc))}"

      assert SdmapSpec.CanonicalJson.encode!(doc) <> "\n" == source
    end
  end

  test "the example of an OTP release is valid and canonically encoded" do
    source = File.read!(Path.join(@examples, "otp-release-map.json"))
    doc = JSON.decode!(source)

    assert SdmapSpec.validate(:map, doc) == :ok
    assert SdmapSpec.CanonicalJson.encode!(doc) <> "\n" == source
  end

  test "a depends_on link leads from an artifact or a library to one of them" do
    map = @examples |> Path.join("otp-release-map.json") |> File.read!() |> JSON.decode!()
    types = Map.new(map["elements"], &{&1["id"], &1["type"]})
    # A calls link that is the only link from its element, so that the
    # links stay sorted when its type changes.
    froms = Enum.frequencies_by(map["links"], & &1["from"])
    j = Enum.find_index(map["links"], &(&1["type"] == "calls" and froms[&1["from"]] == 1))
    depends_on = put_in(map, ["links", Access.at(j), "type"], "depends_on")

    assert Enum.any?(map["links"], &(&1["type"] == "depends_on" and types[&1["to"]] == "library"))

    message = "must lead from an artifact or a library to an artifact or a library"
    assert {:error, [{"/links/#{j}", message}]} == SdmapSpec.validate(:map, depends_on)
  end

  test "the map example's source names the snapshot entry by its value id" do
    [entry] = example(:snapshot)["sources"]
    [source] = example(:map)["sources"]
    assert source["snapshot"] == SdmapSpec.Id.value_id(entry)
  end

  test "an inherited method lists the types it may come from" do
    map = example(:map)
    [element | rest] = map["elements"]

    with_inherited = fn value ->
      %{map | "elements" => [put_in(element, ["attributes", "inherited"], value) | rest]}
    end

    assert SdmapSpec.validate(:map, with_inherited.(["java.util.function.Consumer"])) == :ok

    for broken <- [[], "java.util.function.Consumer", [""]] do
      assert {:error, [{"/elements/0/attributes/inherited" <> _, _} | _]} =
               SdmapSpec.validate(:map, with_inherited.(broken))
    end
  end

  describe "map rules" do
    test "check the control flow of a method" do
      map = example(:map)
      [element | rest] = map["elements"]

      flow = %{
        "nodes" => [
          %{"kind" => "initial"},
          %{"kind" => "decision", "condition" => "owner == null", "line" => 12},
          %{
            "kind" => "call",
            "method" => "com.example.Owner#name()Ljava/lang/String;",
            "line" => 13
          },
          %{"kind" => "return", "line" => 14},
          %{"kind" => "final"}
        ],
        "edges" => [
          %{"from" => 0, "to" => 1},
          %{"from" => 1, "to" => 2, "guard" => "false"},
          %{"from" => 1, "to" => 3, "guard" => "true"},
          %{"from" => 2, "to" => 3},
          %{"from" => 3, "to" => 4}
        ],
        "regions" => [%{"nodes" => [2], "handler" => 3, "exception" => "any"}],
        "truncated" => false
      }

      with_flow = fn flow ->
        %{map | "elements" => [put_in(element, ["attributes", "control_flow"], flow) | rest]}
      end

      assert SdmapSpec.validate(:map, with_flow.(flow)) == :ok

      # The schema: unknown kinds and fields.
      assert {:error, [{"/elements/0/attributes/control_flow/nodes/1/kind", _}]} =
               SdmapSpec.validate(
                 :map,
                 with_flow.(put_in(flow, ["nodes", Access.at(1), "kind"], "jump"))
               )

      assert {:error, _} = SdmapSpec.validate(:map, with_flow.(Map.delete(flow, "truncated")))

      # A call on `this`: only `true`.
      on_this = fn value -> put_in(flow, ["nodes", Access.at(2), "this"], value) end
      assert SdmapSpec.validate(:map, with_flow.(on_this.(true))) == :ok

      assert {:error, [{"/elements/0/attributes/control_flow/nodes/2/this", _}]} =
               SdmapSpec.validate(:map, with_flow.(on_this.(false)))

      # What a call hands to code outside the map: the keys of the methods.
      handed = fn value -> put_in(flow, ["nodes", Access.at(2), "handed"], value) end
      assert SdmapSpec.validate(:map, with_flow.(handed.(["com.example.Task#run()V"]))) == :ok

      assert {:error, [{"/elements/0/attributes/control_flow/nodes/2/handed", _}]} =
               SdmapSpec.validate(:map, with_flow.(handed.([])))

      # What runs in parallel, and the nodes whose code a node waits for.
      parallel = fn more -> update_in(flow, ["nodes", Access.at(2)], &Map.merge(&1, more)) end
      starts = %{"parallel" => true, "waits_for" => [1, 2]}
      assert SdmapSpec.validate(:map, with_flow.(parallel.(starts))) == :ok

      for wrong <- [%{"parallel" => false}, %{"waits_for" => []}, %{"waits_for" => [-1]}] do
        assert {:error, [_ | _]} = SdmapSpec.validate(:map, with_flow.(parallel.(wrong)))
      end

      # The head of a loop over elements: only the three named fields.
      loop = fn value -> put_in(flow, ["nodes", Access.at(1), "for_each"], value) end
      each = %{"variable" => "pet", "element" => "com.example.Pet", "over" => "pets"}
      assert SdmapSpec.validate(:map, with_flow.(loop.(each))) == :ok
      assert SdmapSpec.validate(:map, with_flow.(loop.(%{}))) == :ok

      assert {:error, [{"/elements/0/attributes/control_flow/nodes/1/for_each/index", _}]} =
               SdmapSpec.validate(:map, with_flow.(loop.(Map.put(each, "index", "i"))))

      # A step that only changes local variables: their names, if any.
      update = fn value -> put_in(flow, ["nodes", Access.at(2)], value) end

      assert SdmapSpec.validate(:map, with_flow.(update.(%{"kind" => "update", "line" => 7}))) ==
               :ok

      assert SdmapSpec.validate(
               :map,
               with_flow.(update.(%{"kind" => "update", "variables" => ["total", "i"]}))
             ) == :ok

      assert {:error, [{"/elements/0/attributes/control_flow/nodes/2/variables", _}]} =
               SdmapSpec.validate(
                 :map,
                 with_flow.(update.(%{"kind" => "update", "variables" => []}))
               )

      # Erlang and Elixir: send, receive, and the error the compiler adds.
      for node <- [
            %{"kind" => "send", "line" => 3},
            %{"kind" => "receive"},
            %{"kind" => "throw", "error" => "FunctionClauseError"}
          ] do
        assert SdmapSpec.validate(:map, with_flow.(update.(node))) == :ok
      end

      lambda = %{"kind" => "call", "method" => "x", "lambda" => true}
      receives = &with_flow.(update.(Map.put(lambda, "receives", &1)))
      assert SdmapSpec.validate(:map, receives.([%{"parameter" => 0}, nil])) == :ok
      assert {:error, _} = SdmapSpec.validate(:map, receives.([]))

      assert {:error, [{"/elements/0/attributes/control_flow/nodes/2/error", _}]} =
               SdmapSpec.validate(:map, with_flow.(update.(%{"kind" => "throw", "error" => ""})))

      cleanups = &with_flow.(Map.put(flow, "cleanups", [%{"copies" => &1}]))
      assert SdmapSpec.validate(:map, cleanups.([[1], [2]])) == :ok
      assert {:error, _} = SdmapSpec.validate(:map, cleanups.([[1]]))

      # The rules: numbers of nodes and order.
      broken = %{
        (flow
         |> Map.put("cleanups", [%{"copies" => [[2], [9]]}])
         |> Map.put("nodes", List.update_at(flow["nodes"], 2, &Map.put(&1, "runs", 9))))
        | "edges" => [%{"from" => 0, "to" => 9} | Enum.reverse(flow["edges"])],
          "regions" => [%{"nodes" => [2, 2], "handler" => 7, "exception" => "any"}]
      }

      assert {:error, errors} = SdmapSpec.validate(:map, with_flow.(broken))
      paths = Enum.map(errors, &elem(&1, 0))
      assert "/elements/0/attributes/control_flow/edges/0/to" in paths
      assert "/elements/0/attributes/control_flow/regions/0/handler" in paths
      assert "/elements/0/attributes/control_flow/regions/0/nodes" in paths
      assert "/elements/0/attributes/control_flow/nodes/2/runs" in paths

      assert Enum.any?(
               paths,
               &String.starts_with?(&1, "/elements/0/attributes/control_flow/cleanups/0")
             )

      assert Enum.any?(
               paths,
               &String.starts_with?(&1, "/elements/0/attributes/control_flow/edges/")
             )
    end

    test "check what containers hold" do
      map = example(:map)
      [element | rest] = map["elements"]

      check = fn containers ->
        element = put_in(element, ["attributes", "containers"], containers)
        SdmapSpec.validate(:map, %{map | "elements" => [element | rest]})
      end

      assert check.(%{"a.Map" => %{"holds" => "many", "argument" => 1}}) == :ok
      assert check.(%{"a.Box" => %{"holds" => "one"}}) == :ok

      for wrong <- [
            %{"a.Box" => %{}},
            %{"a.Box" => %{"holds" => "some"}},
            %{"a.Box" => %{"holds" => "one", "argument" => -1}},
            %{"a.Box" => %{"holds" => "one", "more" => 1}}
          ],
          do: assert({:error, [_ | _]} = check.(wrong))
    end

    test "check what a class is stored as" do
      map = example(:map)
      [element | rest] = map["elements"]

      check = fn stored_as ->
        element = put_in(element, ["attributes", "stored_as"], stored_as)
        SdmapSpec.validate(:map, %{map | "elements" => [element | rest]})
      end

      assert check.("entity") == :ok
      assert check.("embedded") == :ok
      assert {:error, [_ | _]} = check.("table")
    end

    test "check the steps of a control flow" do
      map = example(:map)
      [element | rest] = map["elements"]
      node = %{"kind" => "decision", "line" => 1, "computed" => true}
      flow = %{"nodes" => List.duplicate(node, 6), "edges" => [], "regions" => []}
      flow = Map.put(flow, "truncated", false)

      validate = fn attributes ->
        element = update_in(element, ["attributes"], &Map.merge(&1, attributes))
        SdmapSpec.validate(:map, %{map | "elements" => [element | rest]})
      end

      check = fn steps -> validate.(%{"control_flow" => flow, "steps" => steps}) end

      step = fn kind, nodes, more ->
        Map.merge(%{"layer" => "java", "kind" => kind, "nodes" => nodes}, more)
      end

      loop = step.("iteration", [1, 2, 4], %{"head" => 2})
      inner = step.("mechanics", [2], %{})
      at = "/elements/0/attributes/steps"

      # Apart, or one in the other.
      assert check.([loop, inner, step.("mechanics", [5], %{})]) == :ok
      assert check.([loop, step.("proceed", [5], %{})]) == :ok

      # The schema.
      for broken <- [
            [],
            [step.("jump", [1], %{})],
            [Map.delete(inner, "layer")],
            [Map.delete(loop, "head")]
          ] do
        assert {:error, [{^at <> _, _}]} = check.(broken)
      end

      # The rules.
      assert {:error, [{^at, "needs a control_flow"}]} = validate.(%{"steps" => [loop]})
      assert {:error, [{path, _}]} = check.([%{loop | "nodes" => [2, 6]}])
      assert path == at <> "/0/nodes"
      assert {:error, [{path, _}]} = check.([%{loop | "nodes" => [2, 1]}])
      assert path == at <> "/0/nodes"
      assert {:error, [{path, "must be one of the nodes"}]} = check.([%{loop | "head" => 3}])
      assert path == at <> "/0/head"
      assert {:error, [{path, _}]} = check.([loop, step.("mechanics", [2, 3], %{})])
      assert path == at <> "/1/nodes"
      assert {:error, [{path, _}]} = check.([inner, loop])
      assert path == at <> "/1"

      # Of the same nodes, the higher layer comes later.
      assert check.([%{inner | "layer" => "spring"}, inner]) == :ok
    end

    test "check the parts of a creation" do
      map = example(:map)
      [element | rest] = map["elements"]

      flow = %{
        "nodes" => List.duplicate(%{"kind" => "merge"}, 9),
        "edges" => [],
        "regions" => [],
        "truncated" => false
      }

      check = fn parts, more ->
        step = %{"layer" => "java", "kind" => "creation", "nodes" => Enum.to_list(1..7)}
        step = step |> Map.merge(more) |> Map.merge(if parts, do: %{"parts" => parts}, else: %{})
        added = %{"control_flow" => flow, "steps" => [step]}
        element = update_in(element, ["attributes"], &Map.merge(&1, added))
        SdmapSpec.validate(:map, %{map | "elements" => [element | rest]})
      end

      set = %{"node" => 2, "name" => "id", "argument" => 0, "calls" => [3], "chosen_by" => 0}
      branch = %{"guard" => "true", "parts" => [set, %{"call" => 4}]}
      choice = %{"decision" => 1, "branches" => [branch, %{"guard" => "false", "parts" => []}]}
      test = %{"decision" => 6, "on" => "true", "back" => "false"}
      loop = %{"head" => 5, "node" => 7, "name" => "tags", "body" => [test, %{"call" => 6}]}
      more = %{"type" => "p.Order", "result" => "p.Order", "copy" => true}

      assert check.([choice, loop, %{"node" => 7, "name" => "tags", "adds" => true}], more) == :ok

      for broken <- [nil, [], [%{"node" => 1}], [Map.put(set, "more", 1)], [branch]],
          do: assert({:error, [_ | _]} = check.(broken, more))

      for outside <- [
            %{set | "node" => 8},
            %{set | "calls" => [8]},
            put_in(choice, ["branches", Access.at(0), "parts", Access.at(1), "call"], 8),
            put_in(loop, ["body", Access.at(0), "decision"], 8)
          ] do
        assert {:error, [{"/elements/0/attributes/steps/0/parts/0", _}]} =
                 check.([outside], %{})
      end
    end

    test "check the operators of a chain" do
      map = example(:map)
      [element | rest] = map["elements"]

      flow = %{
        "nodes" => List.duplicate(%{"kind" => "merge"}, 6),
        "edges" => [],
        "regions" => [],
        "truncated" => false
      }

      check = fn more ->
        step = %{"layer" => "java", "kind" => "chain", "nodes" => [1, 2, 3]}
        added = %{"control_flow" => flow, "steps" => [Map.merge(step, more)]}
        element = update_in(element, ["attributes"], &Map.merge(&1, added))
        SdmapSpec.validate(:map, %{map | "elements" => [element | rest]})
      end

      operator = %{
        "node" => 3,
        "nodes" => [2],
        "does" => "call_and_wait_at_once",
        "limit" => 4,
        "receives" => "one",
        "elements" => "many",
        "type" => "p.Price"
      }

      failing = %{"node" => 3, "does" => "on_error_return", "error" => "Late", "fails" => true}
      chain = %{"elements" => "optional", "later" => true, "type" => "p.Order"}

      assert check.(Map.put(chain, "operators", [operator, failing, %{"node" => 3}])) == :ok

      for broken <- [
            %{operator | "does" => "flatMap"},
            %{operator | "limit" => -1},
            %{operator | "receives" => "none"},
            Map.delete(operator, "node")
          ],
          do: assert({:error, [_ | _]} = check.(Map.put(chain, "operators", [broken])))

      assert {:error, [_ | _]} = check.(chain)
      assert {:error, [_ | _]} = check.(%{"operators" => [operator]})

      for outside <- [%{operator | "node" => 4}, %{operator | "nodes" => [0]}] do
        assert {:error, [{"/elements/0/attributes/steps/0/operators/0", _}]} =
                 check.(Map.put(chain, "operators", [outside]))
      end
    end

    test "report unsorted elements, unknown references and circles" do
      map = example(:map)
      [a, b | rest] = map["elements"]

      broken = %{
        map
        | "elements" => [
            %{b | "parent" => a["id"]},
            %{a | "parent" => b["id"], "layers" => ["z", "a"], "source" => "other"}
            | rest
          ],
          "links" => [
            %{
              "type" => "calls",
              "from" => a["id"],
              "to" => String.duplicate("0", 64),
              "attributes" => %{}
            }
          ]
      }

      assert {:error, errors} = SdmapSpec.validate(:map, broken)

      # Every element whose parent chain reaches the circle is reported.
      expected = [
        {"/elements/0/parent", "must not lead in a circle"},
        {"/elements/1", "is not sorted after the item before it"},
        {"/elements/1/layers", "must be sorted"},
        {"/elements/1/parent", "must not lead in a circle"},
        {"/elements/1/source", "must be the id of a source of the map"},
        {"/links/0/to", "must be the id of an element of the map"}
      ]

      assert expected -- errors == []
      assert Enum.all?(errors -- expected, &match?({_, "must not lead in a circle"}, &1))
    end

    test "check the attributes of calls links" do
      map = example(:map)
      [calls | rest] = map["links"]

      with_attributes = fn attributes ->
        %{map | "links" => [%{calls | "attributes" => attributes} | rest]}
      end

      assert SdmapSpec.validate(:map, with_attributes.(%{"order" => 0, "dispatch" => true})) ==
               :ok

      assert {:error, [{"/links/0/attributes/dispatch", _}]} =
               SdmapSpec.validate(:map, with_attributes.(%{"dispatch" => false}))

      assert {:error, [{"/links/0/attributes/order", _}]} =
               SdmapSpec.validate(:map, with_attributes.(%{"order" => -1}))

      assert SdmapSpec.validate(:map, with_attributes.(%{"order" => 0, "handed" => true})) == :ok

      assert {:error, [{"/links/0/attributes/handed", _}]} =
               SdmapSpec.validate(:map, with_attributes.(%{"handed" => false}))
    end

    test "check the lines of requests and publishes links" do
      map = example(:map)
      [calls | rest] = map["links"]

      with_lines = fn lines ->
        link = %{calls | "type" => "requests", "attributes" => %{"lines" => lines}}
        {:error, errors} = SdmapSpec.validate(:map, %{map | "links" => [link | rest]})
        for {"/links/0/attributes/lines" <> _ = path, message} <- errors, do: {path, message}
      end

      assert with_lines.([12, 30]) == []
      assert [{"/links/0/attributes/lines", "must be sorted"}] = with_lines.([30, 12])
      assert [{"/links/0/attributes/lines", _} | _] = with_lines.([12, 12])
      assert [{"/links/0/attributes/lines" <> _, _} | _] = with_lines.([0])
      assert [{"/links/0/attributes/lines", _} | _] = with_lines.([])
    end

    test "check the calls that serve an entry" do
      map = example(:map)
      [calls | rest] = map["links"]
      [a, b] = Enum.take(Enum.map(map["elements"], & &1["id"]), 2) |> Enum.sort()

      with_calls = fn list ->
        link = %{calls | "type" => "exposes", "attributes" => %{"calls" => list}}

        case SdmapSpec.validate(:map, %{map | "links" => [link | rest]}) do
          :ok -> []
          {:error, errors} -> for {"/links/0/attributes/calls" <> _, _} = e <- errors, do: e
        end
      end

      assert with_calls.(%{a => [a, b], b => []}) == []

      assert [{"/links/0/attributes/calls/" <> ^a, "must be sorted"}] =
               with_calls.(%{a => [b, a]})

      assert [{"/links/0/attributes/calls/" <> _, _} | _] = with_calls.(%{a => [a, a]})
      assert [{"/links/0/attributes/calls/" <> _, _} | _] = with_calls.(%{a => ["x"]})
      assert [{"/links/0/attributes/calls", "must have ids as keys"}] = with_calls.(%{"x" => [a]})
      assert [{"/links/0/attributes/calls", _} | _] = with_calls.([a])
    end

    test "check the beans that an entry is called on" do
      map = example(:map)
      [calls | rest] = map["links"]

      with_beans = fn type, beans ->
        link = %{calls | "type" => type, "attributes" => %{"beans" => beans}}

        case SdmapSpec.validate(:map, %{map | "links" => [link | rest]}) do
          :ok -> []
          {:error, errors} -> for {"/links/0/attributes/beans" <> _, _} = e <- errors, do: e
        end
      end

      assert with_beans.("listens", ["com.example.First", "com.example.Second"]) == []

      assert [{"/links/0/attributes/beans", "must be sorted"}] =
               with_beans.("listens", ["com.example.Second", "com.example.First"])

      assert [{"/links/0/attributes/beans", _} | _] = with_beans.("exposes", ["a.B", "a.B"])
      assert [{"/links/0/attributes/beans", _} | _] = with_beans.("handles", [])
      assert [{"/links/0/attributes/beans", _} | _] = with_beans.("listens", "a.B")
      assert with_beans.("calls", ["b", "a"]) == []
    end

    test "check the graph data of datasets" do
      map = example(:map)
      contract = SdmapSpec.Contract.attribute("data", "neo4j", "a:b", "(:Movie)")

      errors = fn graph ->
        elements =
          for {e, i} <- Enum.with_index(map["elements"]) do
            if i == 0,
              do: %{
                e
                | "type" => "dataset",
                  "attributes" => %{"contract" => contract, "graph" => graph}
              },
              else: e
          end

        case SdmapSpec.validate(:map, %{map | "elements" => elements}) do
          :ok -> []
          {:error, errors} -> for {"/elements/0/attributes/graph" <> p, _} <- errors, do: p
        end
      end

      title = %{"name" => "title", "type" => "String"}
      node = %{"kind" => "node", "properties" => [title], "identifier" => ["title"]}
      ends = [%{"to" => "Movie"}, %{"from" => "Person", "to" => "Movie"}]
      relationship = %{"kind" => "relationship", "ends" => ends}

      assert errors.(node) == []
      assert errors.(%{"kind" => "node"}) == []
      assert errors.(relationship) == []

      assert errors.(%{node | "properties" => [title, %{"name" => "born"}]}) == ["/properties"]
      assert "/properties" in errors.(%{node | "properties" => [title, %{"name" => "title"}]})
      assert errors.(%{node | "identifier" => ["title", "id"]}) == ["/identifier"]
      assert errors.(%{relationship | "ends" => Enum.reverse(ends)}) == ["/ends"]
      assert [_ | _] = errors.(%{relationship | "ends" => [%{}]})
      assert [_ | _] = errors.(Map.put(node, "ends", ends))
      assert [_ | _] = errors.(%{"kind" => "table"})
      assert [_ | _] = errors.(%{"properties" => [title]})
    end

    test "check the field pairs of maps, copies and derives links" do
      map = example(:map)
      [calls | rest] = map["links"]

      errors = fn type, attributes ->
        link = %{calls | "type" => type, "attributes" => attributes}

        case SdmapSpec.validate(:map, %{map | "links" => [link | rest]}) do
          :ok -> []
          {:error, errors} -> for {"/links/0/attributes" <> _ = path, m} <- errors, do: {path, m}
        end
      end

      column = fn field, column -> %{"field" => field, "column" => column} end

      assert errors.("maps", %{"fields" => [column.("id", "id"), column.("name", "full_name")]}) ==
               []

      assert [{"/links/0/attributes/fields", "must be sorted"}] =
               errors.("maps", %{"fields" => [column.("name", "name"), column.("id", "id")]})

      assert [_ | _] = errors.("maps", %{"fields" => [%{"field" => "id"}]})

      copy = %{"from" => "created", "to" => "created", "via" => "java.lang.String#valueOf()"}
      plain = %{"from" => "id", "to" => "id"}

      assert errors.("copies", %{"fields" => [copy, plain], "methods" => ["a.M#m()V"]}) == []

      assert [{"/links/0/attributes/fields", "must be sorted"}] =
               errors.("copies", %{"fields" => [plain, copy]})

      assert [{"/links/0/attributes/methods", "must be sorted"}] =
               errors.("copies", %{"fields" => [plain], "methods" => ["b.M#m()V", "a.M#m()V"]})

      assert [_ | _] = errors.("copies", %{})
      assert [_ | _] = errors.("copies", %{"fields" => [plain, plain]})

      derived = %{"field" => "label", "path" => "name"}
      computed = %{"field" => "label", "path" => "name", "expression" => "upper(c.name)"}

      assert errors.("derives", %{"fields" => [derived, computed], "heuristic" => true}) == []

      assert [{"/links/0/attributes/fields", "must be sorted"}] =
               errors.("derives", %{"fields" => [computed, derived]})

      assert [_ | _] = errors.("derives", %{})
      assert [_ | _] = errors.("derives", %{"fields" => [%{"field" => "label"}]})
      assert [_ | _] = errors.("derives", %{"fields" => [Map.put(derived, "expression", "")]})

      tags = %{"entity" => "x.Product", "path" => "tags"}
      prices = %{"entity" => "x.Product", "path" => "availabilities.prices"}

      assert errors.("reads", %{"via" => [prices, tags], "heuristic" => true}) == []

      assert [{"/links/0/attributes/via", "must be sorted"}] =
               errors.("reads", %{"via" => [tags, prices]})

      assert [_ | _] = errors.("reads", %{"via" => []})
      assert [_ | _] = errors.("reads", %{"via" => [%{"entity" => "x.Product"}]})
      assert [_ | _] = errors.("reads", %{"via" => [%{tags | "path" => "a..b"}]})

      assert errors.("reads", %{"via" => [tags], "named" => true}) == []
      assert [_ | _] = errors.("reads", %{"named" => true})
      assert [_ | _] = errors.("reads", %{"via" => [tags], "named" => false})

      assert errors.("writes", %{"via" => [prices, tags]}) == []

      assert [{"/links/0/attributes/via", "must be sorted"}] =
               errors.("writes", %{"via" => [tags, prices]})

      order = %{"entity" => "x.Order", "events" => ~w(persist update)}
      item = %{"entity" => "x.Item", "events" => ["load"]}

      for type <- ~w(reads writes) do
        assert errors.(type, %{"lifecycle" => [item, order]}) == []

        assert [{"/links/0/attributes/lifecycle", _}] =
                 errors.(type, %{"lifecycle" => [order, item]})

        assert [{"/links/0/attributes/lifecycle", _}] =
                 errors.(type, %{"lifecycle" => [item, item]})

        assert [{"/links/0/attributes/lifecycle", _}] =
                 errors.(type, %{"lifecycle" => [%{order | "events" => ~w(update persist)}]})

        assert [_ | _] = errors.(type, %{"lifecycle" => []})
        assert [_ | _] = errors.(type, %{"lifecycle" => [%{order | "events" => ["save"]}]})
        assert [_ | _] = errors.(type, %{"lifecycle" => [%{order | "events" => []}]})
        assert [_ | _] = errors.(type, %{"lifecycle" => [%{"entity" => "x.Order"}]})

        assert errors.(type, %{"entities" => ~w(x.Book x.Gadget)}) == []

        assert [{"/links/0/attributes/entities", "must be sorted, each once"}] =
                 errors.(type, %{"entities" => ~w(x.Gadget x.Book)})

        assert [{"/links/0/attributes/entities", _}] =
                 errors.(type, %{"entities" => ~w(x.Book x.Book)})

        assert [_ | _] = errors.(type, %{"entities" => []})
        assert [_ | _] = errors.(type, %{"entities" => [""]})
      end

      for type <- ~w(requests publishes) do
        assert errors.(type, %{"clients" => ~w(a1 b2), "heuristic" => true}) == []

        assert [{"/links/0/attributes/clients", "must be sorted, each once"}] =
                 errors.(type, %{"clients" => ~w(b2 a1)})

        assert [{"/links/0/attributes/clients", _}] = errors.(type, %{"clients" => ~w(a1 a1)})
        assert [_ | _] = errors.(type, %{"clients" => []})
        assert [_ | _] = errors.(type, %{"clients" => [""]})
      end
    end

    test "check when a listens link runs" do
      map = example(:map)
      [calls | rest] = map["links"]

      errors = fn attributes ->
        link = %{calls | "type" => "listens", "attributes" => attributes}

        case SdmapSpec.validate(:map, %{map | "links" => [link | rest]}) do
          :ok -> []
          {:error, errors} -> for {"/links/0/attributes/" <> path, _} <- errors, do: path
        end
      end

      valid = %{"synchronous" => true, "phase" => "after_commit", "condition" => "#e.big"}
      assert "synchronous" not in errors.(valid)
      assert "phase" not in errors.(valid)
      assert "condition" not in errors.(valid)
      assert "synchronous" in errors.(%{"synchronous" => false})
      assert "phase" in errors.(%{"phase" => "After Commit"})
      assert "condition" in errors.(%{"condition" => ""})
    end

    test "check overrides and implements links" do
      map = example(:map)
      [calls | rest] = map["links"]
      %{"from" => method, "to" => other} = calls
      class = Enum.find(map["elements"], &(&1["type"] == "unit"))["id"]

      with_link = fn link ->
        %{map | "links" => Enum.sort_by([link | rest], &{&1["from"], &1["type"], &1["to"]})}
      end

      for type <- ["overrides", "implements"] do
        check_overriding(with_link, type, method, other, class)
      end
    end

    defp check_overriding(with_link, type, method, other, class) do
      overrides = %{"type" => type, "from" => method, "to" => other, "attributes" => %{}}

      assert SdmapSpec.validate(:map, with_link.(overrides)) == :ok

      assert SdmapSpec.validate(
               :map,
               with_link.(put_in(overrides, ["attributes", "via"], ["a.B", "a.C"]))
             ) == :ok

      assert {:error, [{_, "must be sorted"}]} =
               SdmapSpec.validate(
                 :map,
                 with_link.(put_in(overrides, ["attributes", "via"], ["a.C", "a.B"]))
               )

      assert {:error, [{_, "must not be the function that links to it"}]} =
               SdmapSpec.validate(:map, with_link.(%{overrides | "to" => method}))

      assert {:error, [{_, "must lead from a function to a function"}]} =
               SdmapSpec.validate(:map, with_link.(%{overrides | "to" => class}))

      assert {:error, [{_, _}]} =
               SdmapSpec.validate(:map, with_link.(put_in(overrides, ["attributes", "via"], [])))

      lambda = put_in(overrides, ["attributes", "lambda"], true)

      if type == "implements" do
        assert SdmapSpec.validate(:map, with_link.(lambda)) == :ok

        assert {:error, [{_, "must not be given for a lambda"}]} =
                 SdmapSpec.validate(
                   :map,
                   with_link.(put_in(lambda, ["attributes", "via"], ["a.B"]))
                 )
      else
        assert {:error, [{_, "is only for implements links"}]} =
                 SdmapSpec.validate(:map, with_link.(lambda))
      end

      assert {:error, [{_, _}]} =
               SdmapSpec.validate(
                 :map,
                 with_link.(put_in(lambda, ["attributes", "lambda"], false))
               )
    end

    test "report duplicate links" do
      map = example(:map)
      [link | _] = map["links"]

      assert {:error, [{"/links/1", "duplicates the item before it"}]} =
               SdmapSpec.validate(:map, %{map | "links" => [link, link]})
    end

    test "report unsorted analyzers and unknown statuses" do
      map = example(:map)
      [jar, spring] = map["analyzers"]

      assert {:error, [{"/analyzers/1", "is not sorted after the item before it"}]} =
               SdmapSpec.validate(:map, %{map | "analyzers" => [spring, jar]})

      assert {:error, [{"/analyzers/0/status", _}]} =
               SdmapSpec.validate(:map, %{map | "analyzers" => [%{jar | "status" => "maybe"}]})

      assert {:error, [{"", "is missing the member analyzers"}]} =
               SdmapSpec.validate(:map, Map.delete(map, "analyzers"))
    end
  end

  test "report a represents link to itself, a second representer and circles" do
    map = example(:map)
    component = Enum.find(map["elements"], &(&1["type"] == "component"))
    class = Enum.find(map["elements"], &(&1["type"] == "unit"))
    package = Enum.find(map["elements"], &(&1["type"] == "namespace"))
    link = &%{"type" => "represents", "from" => &1["id"], "to" => &2["id"], "attributes" => %{}}
    sorted = &Enum.sort_by(&1, fn l -> {l["from"], l["type"], l["to"]} end)
    index = &Enum.find_index(&1, fn l -> l["from"] == &2["id"] and l["to"] == &3["id"] end)

    links = sorted.([link.(component, class), link.(package, class), link.(class, class)])
    assert {:error, errors} = SdmapSpec.validate(:map, %{map | "links" => links})
    second = Enum.max([index.(links, component, class), index.(links, package, class)])

    assert {"/links/#{index.(links, class, class)}/to",
            "must not be the element that represents it"} in errors

    assert {"/links/#{second}/to", "is already represented by another element"} in errors

    circle = sorted.([link.(component, class), link.(class, package), link.(package, component)])
    assert {:error, errors} = SdmapSpec.validate(:map, %{map | "links" => circle})

    for {from, to} <- [{component, class}, {class, package}, {package, component}] do
      assert {"/links/#{index.(circle, from, to)}/from",
              "represents an element that it is represented by, in a circle"} in errors
    end
  end

  test "accept a chain of representers" do
    map = example(:map)
    component = Enum.find(map["elements"], &(&1["type"] == "component"))
    class = Enum.find(map["elements"], &(&1["type"] == "unit"))
    package = Enum.find(map["elements"], &(&1["type"] == "namespace"))
    link = &%{"type" => "represents", "from" => &1["id"], "to" => &2["id"], "attributes" => %{}}

    links =
      Enum.sort_by(
        [link.(component, class), link.(package, component)],
        &{&1["from"], &1["type"], &1["to"]}
      )

    assert SdmapSpec.validate(:map, %{map | "links" => links}) == :ok
  end

  test "accept the example's represents link" do
    assert [%{"type" => "represents"}] =
             Enum.filter(example(:map)["links"], &(&1["type"] == "represents"))

    assert SdmapSpec.validate(:map, example(:map)) == :ok
  end

  describe "inferences" do
    defp inference(kind, elements, value \\ 83) do
      %{
        "id" => SdmapSpec.Id.inference_id(kind, elements, "schema_matching"),
        "kind" => kind,
        "elements" => elements,
        "value" => value,
        "method" => "schema_matching",
        "model" => "rules 1",
        "attributes" => %{}
      }
    end

    defp with_inferences(inferences) do
      example(:map)
      |> Map.put("inferencers", [
        %{"type" => "similarity", "version" => "0.1.0", "status" => "ran"}
      ])
      |> Map.put("inferences", Enum.sort_by(inferences, & &1["id"]))
    end

    defp element_ids, do: example(:map)["elements"] |> Enum.map(& &1["id"]) |> Enum.sort()

    test "a map may hold estimates apart from its facts" do
      [a, b, c | _] = element_ids()

      assert SdmapSpec.validate(
               :map,
               with_inferences(
                 Enum.sort_by(
                   [
                     inference("similar", [a, b]),
                     inference("family", [a, b, c], 61),
                     inference("match", [b, c], 40)
                   ],
                   & &1["id"]
                 )
               )
             ) == :ok
    end

    test "checks kind, value, id, order and elements of each estimate" do
      [a, b, c | _] = element_ids()

      errors = fn inference ->
        {:error, errors} = SdmapSpec.validate(:map, with_inferences([inference]))
        for {"/inferences/0" <> path, _} <- errors, do: path
      end

      assert "/elements" in errors.(inference("similar", [a, b, c]))
      assert "/elements" in errors.(inference("match", [a, b, c]))
      assert "/value" in errors.(inference("similar", [a, b], 101))
      assert "/value" in errors.(inference("similar", [a, b], 0.83))
      assert "/elements" in errors.(inference("family", [b, a]))
      assert "/id" in errors.(%{inference("similar", [a, b]) | "method" => "other"})
      assert "/elements/1" in errors.(inference("similar", [a, String.duplicate("f", 64)]))
    end

    test "inferences are sorted by id" do
      [a, b, c | _] = element_ids()

      sorted =
        Enum.sort_by([inference("similar", [a, b]), inference("similar", [a, c])], & &1["id"])

      map = Map.put(with_inferences([]), "inferences", Enum.reverse(sorted))
      assert {:error, [{"/inferences/1", _}]} = SdmapSpec.validate(:map, map)
    end

    test "a configuration may list inferencers, each type once" do
      config =
        Map.put(example(:config), "inferencers", [%{"type" => "similarity", "options" => %{}}])

      assert SdmapSpec.validate(:config, config) == :ok

      twice = Map.update!(config, "inferencers", &(&1 ++ &1))
      assert {:error, [{"/inferencers/1" <> _, _}]} = SdmapSpec.validate(:config, twice)
    end

    test "a configuration may list dialects, each type once" do
      config =
        Map.put(example(:config), "dialects", [
          %{"type" => "thymeleaf", "options" => %{}},
          %{"type" => "htmx", "enabled" => false}
        ])

      assert SdmapSpec.validate(:config, config) == :ok

      twice = Map.update!(config, "dialects", &(&1 ++ &1))
      assert {:error, errors} = SdmapSpec.validate(:config, twice)
      assert Enum.map(errors, &elem(&1, 0)) == ["/dialects/2/type", "/dialects/3/type"]

      assert {:error, [{"/dialects/0/colour", _}]} =
               SdmapSpec.validate(
                 :config,
                 Map.put(config, "dialects", [%{"type" => "x", "colour" => 1}])
               )
    end
  end

  describe "parts of sources" do
    test "have the id of the source, a slash and their name; a configuration may not name them" do
      with_id = fn doc, id -> put_in(doc, ["sources", Access.at(0), "id"], id) end

      for id <- ["shop/shop-core", "shop/Shop.Core_2"] do
        assert SdmapSpec.validate(:snapshot, with_id.(example(:snapshot), id)) == :ok
      end

      for id <- ["/core", "shop/", "shop/a/b", "Shop/core", "shop/a b"],
          kind <- [:snapshot, :map] do
        assert {:error, errors} = SdmapSpec.validate(kind, with_id.(example(kind), id))
        assert Enum.any?(errors, &match?({"/sources/0/id", _}, &1))
      end

      assert {:error, [{"/sources/0/id", _} | _]} =
               SdmapSpec.validate(:config, with_id.(example(:config), "shop/core"))
    end
  end

  describe "snapshot rules" do
    test "report unsorted items" do
      snapshot = example(:snapshot)
      [source] = snapshot["sources"]
      [item] = source["items"]
      source = %{source | "items" => [%{item | "key" => "b"}, %{item | "key" => "a"}]}

      assert SdmapSpec.validate(:snapshot, %{snapshot | "sources" => [source]}) ==
               {:error, [{"/sources/0/items/1", "is not sorted after the item before it"}]}
    end
  end

  describe "configuration" do
    test "an analyzer can be disabled" do
      config = %{example(:config) | "analyzers" => [%{"type" => "spring", "enabled" => false}]}
      assert SdmapSpec.validate(:config, config) == :ok

      assert {:error, [{"/analyzers/0/enabled", _}]} =
               SdmapSpec.validate(:config, %{
                 config
                 | "analyzers" => [%{"type" => "x", "enabled" => "no"}]
               })
    end

    test "reports schema errors with pointers" do
      config = example(:config)
      [source] = config["sources"]

      broken = %{
        config
        | "sources" => [
            Map.delete(%{source | "mode" => "sometimes"}, "revision"),
            Map.delete(source, "revision")
          ],
          "snapshot" => "../outside"
      }

      broken = Map.put(broken, "views", [%{"name" => "Code", "layers" => []}])
      assert {:error, errors} = SdmapSpec.validate(:config, Map.put(broken, "extra", 1))

      assert errors == [
               {"/extra", "is not an allowed member"},
               {"/snapshot", "must match the pattern ^(?!/)(?!.*(^|/)\\.\\.(/|$))[^\\\\]+$"},
               {"/sources/0/mode", ~s(must be one of "frozen", "pinned", "refreshed")},
               {"/sources/1", "is missing the member revision"},
               {"/views/0/layers", "must have at least 1 items"},
               {"/views/0/name", "must match the pattern ^[a-z][a-z0-9_-]{0,63}$"}
             ]
    end

    test "reports rule errors" do
      config = example(:config)
      [source] = config["sources"]
      [output] = config["outputs"]

      broken = %{
        config
        | "sources" => [source, source],
          "outputs" => [
            output,
            output,
            %{output | "path" => "sdmap/snapshot/x"}
          ],
          "analyzers" => [%{"type" => "jar"}, %{"type" => "jar"}],
          "views" => [%{"name" => "code"}, %{"name" => "code", "layers" => ["java"]}]
      }

      assert SdmapSpec.validate(:config, broken) ==
               {:error,
                [
                  {"/analyzers/1/type", "must be unique"},
                  {"/outputs/1/path", "must be unique"},
                  {"/outputs/2/path", "must not overlap the snapshot path"},
                  {"/sources/1/id", "must be unique"},
                  {"/views/1/name", "must be unique"}
                ]}
    end
  end
end
