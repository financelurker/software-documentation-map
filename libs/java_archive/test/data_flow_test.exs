# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJavaArchive.DataFlowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapJavaArchive.{ClassFile, DataFlow, Objects, Zip}

  # Classes built by javac from test/fixtures/control-flow/src (build.sh).
  @jar Path.expand("fixtures/control-flow/control-flow.jar", __DIR__)

  defp parsed(name) do
    jar = File.read!(@jar)
    {:ok, entries, _} = Zip.entries(jar)
    entry = Enum.find(entries, &(&1.name == "io/sdmap/flow/" <> name <> ".class"))
    {:ok, bytes} = Zip.read(jar, entry)
    {:ok, c} = ClassFile.parse(bytes, control_flow: true)
    c
  end

  defp nodes(method) do
    m = Enum.find(parsed("Fills").methods, &(&1.name == method))
    m.control_flow["nodes"]
  end

  defp call(nodes, name, nth \\ 0) do
    nodes
    |> Enum.with_index()
    |> Enum.filter(fn {n, _} -> n["kind"] == "call" and n["method"] =~ "#" <> name <> "(" end)
    |> Enum.at(nth)
  end

  test "a builder chain: each setter is made on the result of the one before" do
    nodes = nodes("chain")
    {_, builder} = call(nodes, "builder")
    {_, get_name} = call(nodes, "getName")
    {id, id_at} = call(nodes, "id")
    {_, helper} = call(nodes, "total")
    {total, total_at} = call(nodes, "total", 1)
    {status, _} = call(nodes, "status")

    assert id["on"] == %{"node" => builder}
    assert id["from"] == [%{"node" => get_name}]
    assert total["on"] == %{"node" => id_at}
    assert total["from"] == [%{"node" => helper}]
    assert status["on"] == %{"node" => total_at}

    assert status["from"] == [
             %{"one_of" => [%{"constant" => ~S("new")}, %{"constant" => ~S("old")}]}
           ]
  end

  test "two objects filled in turn get their own values" do
    nodes = nodes("split")
    {_, a} = call(nodes, "builder")
    {_, c} = call(nodes, "builder", 1)
    {_, name_a} = call(nodes, "getName")
    {_, name_c} = call(nodes, "getName", 1)

    assert {%{"on" => %{"node" => ^a}, "from" => [%{"computed" => [%{"node" => ^name_a}]}]}, _} =
             call(nodes, "id")

    assert {%{"on" => %{"node" => ^c}, "from" => [%{"computed" => [%{"node" => ^name_c}]}]}, _} =
             call(nodes, "id", 1)

    {_, total_a} = call(nodes, "total")
    {amount_a, _} = call(nodes, "total", 1)
    assert amount_a["on"] == %{"node" => a}
    assert amount_a["from"] == [%{"computed" => [%{"constant" => "…"}, %{"node" => total_a}]}]
  end

  # The uses of the calls in a straight static method `m(A, B)`.
  defp uses(instructions) do
    pcs = 0..(length(instructions) - 1)
    code = instructions |> Enum.with_index() |> Map.new(fn {i, pc} -> {pc, {i, pc + 1}} end)
    DataFlow.uses([%{pcs: Enum.to_list(pcs), next: []}], code, MapSet.new(), "(LA;LB;)V", true)
  end

  @all {:invoke, {"T", "all", "([Ljava/lang/Object;)V"}, :static}

  test "an array filled for a call is computed from its elements" do
    put = fn i, value -> [:dup, {:int, i}, value, {:stack, 3, 0}] end
    array = [{:int, 2}, :new_array] ++ put.(0, {:load, 0}) ++ put.(1, {:load, 1})

    assert %{10 => %{from: [{:computed, [{:parameter, 0}, {:parameter, 1}]}]}} =
             uses(array ++ [@all])

    # Without elements, or kept in a variable where it may change: unknown.
    assert %{2 => %{from: [:unknown]}} = uses([{:int, 0}, :new_array, @all])
    assert %{12 => %{from: [:unknown]}} = uses(array ++ [{:store, 2}, {:load, 2}, @all])

    # Past a few elements: unknown.
    many = Enum.flat_map(0..6, &put.(&1, {:load, 0}))
    assert %{30 => %{from: [:unknown]}} = uses([{:int, 7}, :new_array] ++ many ++ [@all])
  end

  test "a constructor's call of the one of its superclass has its arguments" do
    nodes = Enum.find(parsed("NotFound").methods, &(&1.name == "<init>")).control_flow["nodes"]

    assert Enum.any?(
             nodes,
             &(&1["kind"] == "call" and &1["method"] =~ "#<init>(" and
                 &1["from"] == [%{"parameter" => 0}])
           )
  end

  test "a value set under a condition, and a constructor's object" do
    nodes = nodes("guarded")
    {_, id_at} = call(nodes, "id")
    {status, _} = call(nodes, "status")
    assert status["on"] == %{"node" => id_at}

    copy = nodes("copy")
    create_at = Enum.find_index(copy, &(&1["kind"] == "create"))
    {_, get_name} = call(copy, "getName")
    {set_name, _} = call(copy, "setName")
    assert set_name["on"] == %{"node" => create_at}
    assert set_name["from"] == [%{"node" => get_name}]
  end

  test "fluent setters of a builder" do
    methods = parsed("Fills$Summary$Builder").methods
    assert Enum.find(methods, &(&1.name == "id")).property == {:fluent, "id"}
    assert Enum.find(methods, &(&1.name == "build")).property == nil
  end

  test "methods that return the object itself" do
    chain = fn class, name, desc ->
      Enum.find(parsed(class).methods, &(&1.name == name and &1.descriptor =~ desc)).chain
    end

    self = {"io.sdmap.flow.Fills$PartBuilder", "self", "()Lio/sdmap/flow/Fills$PartBuilder;"}

    impl =
      {"io.sdmap.flow.Fills$PartBuilderImpl", "self", "()Lio/sdmap/flow/Fills$PartBuilderImpl;"}

    assert chain.("Fills$PartBuilder", "id", "") == {:set, "id", self}
    assert chain.("Fills$PartBuilderImpl", "self", "Impl;") == :self
    assert chain.("Fills$PartBuilderImpl", "self", "Builder;") == {:self, impl}
    assert chain.("Fills$Tagged$Builder", "tag", "") == {:add, "tags"}
    assert chain.("Fills$Summary$Builder", "id", "") == nil
    assert chain.("Fills$Summary$Builder", "build", "") == nil
  end

  test "the value a method returns, on each path" do
    nodes =
      Enum.find(parsed("Fills$Tagged").methods, &(&1.name == "withName")).control_flow["nodes"]

    create = Enum.find_index(nodes, &(&1["kind"] == "create"))
    values = for %{"kind" => "return", "value" => v} <- nodes, do: v
    assert values == [%{"one_of" => [%{"this" => true}, %{"node" => create}]}]

    assert Enum.at(nodes, create)["from"] == [
             %{"parameter" => 0},
             %{"field" => "tags", "of" => %{"this" => true}}
           ]
  end

  # The class with the objects in its containers, and those that each call
  # to the JDK names: by class, or a static field.
  defp objects(name) do
    [class | _] = Objects.mark(for n <- [name, "Owner", "NotFound"], do: parsed(n))

    calls =
      for %{name: name, control_flow: %{"nodes" => nodes}} <- class.methods,
          %{"objects" => values, "method" => "java.util." <> key} <- nodes do
        [call, _] = String.split(key, "(", parts: 2)

        objects =
          for v <- values,
              do: v["class"] || v["static"] || Enum.at(nodes, v["node"])["class"]

        {name, call |> String.split(".") |> List.last(), objects}
      end

    {class, calls}
  end

  test "the objects in a collection that a method makes" do
    {_, results} = objects("Taken")

    [owner, _] = both = ["io.sdmap.flow.Owner", "io.sdmap.flow.NotFound"]
    one = [owner]

    # Not: an unknown element, an array from elsewhere, a `map` that
    # returns something else, constants.
    assert results == [
             {"loop", "List#of", both},
             {"loop", "List#iterator", both},
             {"loop", "Iterator#next", both},
             {"first", "Set#of", one},
             {"first", "Set#iterator", one},
             {"first", "Iterator#next", one},
             {"cast", "Optional#of", one},
             {"cast", "Optional#map", one},
             {"cast", "Optional#get", one},
             {"orThrow", "Optional#ofNullable", one},
             {"orThrow", "Optional#orElseThrow", one},
             {"changeable", "ArrayList#<init>", one},
             {"changeable", "List#of", one},
             {"changeable", "List#get", one},
             {"changed", "Optional#of", one}
           ]
  end

  test "the objects in containers and fields that only the code in sight fills" do
    {class, results} = objects("Held")
    [owner, not_found] = both = ["io.sdmap.flow.Owner", "io.sdmap.flow.NotFound"]

    # Not: what other code gets (`shown`, `lostInCatch`), may
    # change (`addedByLibrary`, `throughView`) or puts there (`unknown`).
    assert results == [
             {"fromField", "List#get", Enum.sort(both)},
             {"fromMap", "Map#get", [owner]},
             {"list", "ArrayList#<init>", both},
             {"list", "List#of", [not_found]},
             {"list", "List#get", both},
             {"handedOn", "ArrayList#<init>", [owner]},
             {"handedOn", "List#get", [owner]},
             {"sized", "List#get", [owner]},
             {"made", "HashMap#<init>", [not_found]},
             {"made", "Map#computeIfAbsent", [not_found]},
             {"reference", "AtomicReference#<init>", [owner]},
             {"reference", "AtomicReference#get", [owner]},
             {"later", "CompletableFuture#supplyAsync", [owner]},
             {"later", "CompletableFuture#join", [owner]},
             {"supplied", "Supplier#get", [owner]},
             {"checked", "Objects#requireNonNull", ["io.sdmap.flow.Held#SINGLE"]}
           ]

    assert for(%{objects: objects} = f <- class.fields, do: {f.name, objects}) == [
             {"SINGLE", [owner]},
             {"EITHER", Enum.sort(both)},
             {"byName", [owner]},
             {"filled", Enum.sort(both)}
           ]
  end

  test "the elements of an array that only its method fills" do
    returned = fn name ->
      m = Enum.find(parsed("Held").methods, &(&1.name == name))
      for %{"kind" => "return"} = n <- m.control_flow["nodes"], do: n["value"]
    end

    assert [%{"one_of" => [%{"node" => _}, %{"node" => _}]}, %{"constant" => "null"}] =
             returned.("array")

    assert returned.("changedArray") == [nil]
    assert returned.("handedArray") == [nil]
  end

  test "the value a method stores in a field" do
    stored = fn class, name ->
      nodes = Enum.find(parsed(class).methods, &(&1.name == name)).control_flow["nodes"]
      for %{"kind" => "write", "field" => field} = n <- nodes, do: {field, n["value"]}
    end

    assert stored.("Fills$Tagged", "<init>") == [
             {"name", %{"parameter" => 0}},
             {"tags", %{"parameter" => 1}}
           ]

    assert [{"tags", %{"node" => _}}] = stored.("Fills$Tagged$Builder", "tag")
  end

  ## The value each setter gets, for generated code

  @object "(Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)V"

  # A value as code and as what DataFlow should find for it.
  defp source do
    one_of([
      map(integer(0..2), &{:parameter, &1}),
      map(integer(-5..5), &{:constant, &1}),
      map(integer(0..2), &{:getter, &1})
    ])
  end

  defp step do
    gen all(object <- integer(0..1), value <- source(), via_local <- boolean()) do
      {object, value, via_local}
    end
  end

  # Code for the steps, numbered by pc, and the use expected at each setter.
  defp program(steps) do
    start = [
      {:invoke, {"B", "builder", "()LB;"}, :static},
      {:store, 3},
      {:invoke, {"B", "builder", "()LB;"}, :static},
      {:store, 4}
    ]

    {code, expected} =
      Enum.reduce(steps, {Enum.reverse(start), []}, fn {object, value, via_local}, {code, exp} ->
        {code, v} = emit_value(value, code)
        code = if via_local, do: [{:store, 9} | code], else: code
        code = [{:load, 3 + object} | code]
        code = if via_local, do: [{:load, 9} | code], else: [{:swap, nil} | code]
        code = [{:invoke, {"B", "set", "(Ljava/lang/Object;)LB;"}, :virtual} | code]
        at = length(code) - 1
        {[:pop | code], [{at, %{on: {:result, 2 * object}, from: [v]}} | exp]}
      end)

    instrs = code |> Enum.reverse() |> Enum.map(&swap_fix/1)
    map = instrs |> Enum.with_index() |> Map.new(fn {i, pc} -> {pc, {i, pc + 1}} end)
    {map, length(instrs), expected}
  end

  # The value sits below the object when it is not kept in a local: swap.
  defp swap_fix({:swap, nil}), do: :swap
  defp swap_fix(i), do: i

  defp emit_value({:parameter, i}, code), do: {[{:load, i} | code], {:parameter, i}}

  defp emit_value({:constant, n}, code),
    do: {[{:int, n} | code], {:constant, Integer.to_string(n)}}

  defp emit_value({:getter, i}, code) do
    code = [{:invoke, {"P", "get", "()Ljava/lang/Object;"}, :virtual}, {:load, i} | code]
    {code, {:result, length(code) - 1}}
  end

  property "each setter gets exactly the value given to it, on the right object" do
    check all(steps <- list_of(step(), min_length: 1, max_length: 12)) do
      {code, size, expected} = program(steps)
      blocks = [%{pcs: Enum.to_list(0..(size - 1)), next: []}]
      uses = DataFlow.uses(blocks, code, MapSet.new(), @object, true)
      for {pc, use} <- expected, do: assert(uses[pc] == use)
    end
  end

  property "a local set on two paths holds one of both values after they join" do
    check all(a <- source(), b <- source(), a != b) do
      {code0, va} = emit_value(a, [])
      pre = Enum.reverse([{:store, 9} | code0])
      {code1, vb} = emit_value(b, [])
      then_code = Enum.reverse([{:store, 9} | code1])
      tail = [{:load, 9}, {:invoke, {"S", "take", "(Ljava/lang/Object;)V"}, :static}]

      # pcs: pre, if, then, tail; the getter results are numbered by pc.
      {va, pre} = renumber(va, pre, 0)
      cond_pc = length(pre)
      {vb, then_code} = renumber(vb, then_code, cond_pc + 1)
      then_end = cond_pc + 1 + length(then_code)
      tail_pc = then_end
      instrs = pre ++ [{:if, 0, :eq, tail_pc}] ++ then_code ++ tail

      code = instrs |> Enum.with_index() |> Map.new(fn {i, pc} -> {pc, {i, pc + 1}} end)

      blocks = [
        %{pcs: Enum.to_list(0..cond_pc), next: [1, 2]},
        %{pcs: Enum.to_list((cond_pc + 1)..(then_end - 1)), next: [2]},
        %{pcs: [tail_pc, tail_pc + 1], next: []}
      ]

      uses = DataFlow.uses(blocks, code, MapSet.new(), @object, true)
      assert uses[tail_pc + 1].from == [{:one_of, Enum.sort([va, vb])}]
    end
  end

  defp renumber({:result, at}, code, offset), do: {{:result, at + offset}, code}
  defp renumber(v, code, _offset), do: {v, code}
end
