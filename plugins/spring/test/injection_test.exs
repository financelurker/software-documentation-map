# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapSpring.InjectionTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapSpring.TestHelper

  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson
  alias SdmapSpring.{Analyzer, Injection}

  @golden Path.expand("golden/injection-app.jsonl", __DIR__)
  @package "io.sdmap.injection."
  @annotations "org.springframework.beans.factory.annotation."

  defp short(key), do: key && String.replace_prefix(key, @package, "")

  defp analyze(elements) do
    {:ok, c} = Analyzer.analyze(injection_app(elements))
    c
  end

  # The points of the `injects` links, by the names of the two classes:
  # the beans at each field or method, nil where they are not known.
  defp points(elements \\ injection_app_elements()) do
    names = Map.new(elements, &{&1.id, short(&1.key)})

    for %Link{type: "injects"} = l <- analyze(elements).links, into: %{} do
      points =
        for p <- l.attributes["points"] || [], into: %{} do
          {short(p["field"] || p["method"]), p["beans"] && Enum.map(p["beans"], &short/1)}
        end

      {{names[l.from], names[l.to]}, points}
    end
  end

  # The elements with the attributes of the class or method `key` changed.
  defp change(key, fun) do
    for e <- injection_app_elements() do
      if e.key == @package <> key, do: %{e | attributes: fun.(e.attributes)}, else: e
    end
  end

  defp field(attributes, name, fun) do
    Map.update!(attributes, "fields", &Enum.map(&1, change_named(name, fun)))
  end

  defp change_named(name, fun), do: &if(&1["name"] == name, do: fun.(&1), else: &1)

  test "each injection point names the beans that arrive there" do
    points = points()
    both = ["MailNotifier", "SmsNotifier"]

    # The primary bean, the qualified one, all of a collection, the field
    # of the super class and the `@Lookup` method.
    assert points[{"Client", "Notifier"}] == %{
             "notifier" => ["SmsNotifier"],
             "mail" => ["MailNotifier"],
             "all" => both,
             "inherited" => ["SmsNotifier"],
             "Client#fresh()Lio/sdmap/injection/Notifier;" => ["SmsNotifier"]
           }

    # The bean named like the field, all of a map, all a provider may give.
    # The parameter that goes on to the super class fills its field.
    assert points[{"Client", "Store"}] == %{
             "memory" => ["MemoryStore"],
             "store" => ["FileStore"],
             "stores" => ["FileStore", "MemoryStore"],
             "provider" => ["FileStore", "MemoryStore"]
           }

    assert points[{"Client", "Handler"}] == %{"orders" => ["OrderHandler"]}
    assert points[{"Client", "Mapper"}] == %{"mapper" => ["MapperDecorator"]}
    assert points[{"MapperDecorator", "Mapper"}] == %{"delegate" => ["MapperImpl_"]}
  end

  test "a bean that is injected into itself has a link to its class" do
    own = &field(&1, "memory", fn f -> Map.put(f, "type", @package <> "Client") end)

    refute is_map_key(points(), {"Client", "Client"})
    assert points(change("Client", own))[{"Client", "Client"}] == %{"memory" => ["Client"]}
  end

  test "the beans of the other jar sources arrive at the points of a class" do
    input = modules()
    {:ok, c} = Analyzer.analyze(input)
    where = Map.new(input.elements, &{&1.id, {&1.source, String.replace(&1.key, ~r/^.*\./, "")}})

    assert for(
             %Link{type: "injects"} = l <- c.links,
             do: {where[l.from], where[l.to], l.attributes}
           )
           |> Enum.sort() == [
             {{"core", "StoredNotices"}, {"core", "Audit"},
              %{
                "points" => [%{"field" => "audit", "beans" => ["io.sdmap.modules.web.LogAudit"]}]
              }},
             {{"web", "NoticeController"}, {"core", "Notices"},
              %{
                "points" => [
                  %{"field" => "notices", "beans" => ["io.sdmap.modules.core.StoredNotices"]}
                ]
              }}
           ]
  end

  test "a bean that code makes has the class the code returns" do
    points = points()

    assert points[{"Client", "Clock"}] == %{"clock" => ["SystemClock"]}
    assert points[{"Client", "Gateway"}] == %{"gateway" => ["HttpGateway"]}

    assert points[{"Client", "Greeter"}] == %{
             "greeter" => ["Made#lambda$greeter$0()Ljava/lang/String;"]
           }

    # `Codec.of(clock)`: the class is not in the code of the method.
    assert points[{"Client", "Codec"}] == %{"codec" => nil}
    # The parameter of a `@Bean` method is injected, but held in no field.
    assert points[{"Made", "Clock"}] == %{}
  end

  test "a point of a generic super class has the type that the class gives its parameter" do
    component = %{"type" => "org.springframework.stereotype.Component", "values" => %{}}
    autowired = %{"type" => @annotations <> "Autowired", "values" => %{}}
    [first | _] = elements = injection_app_elements()

    class = fn name, attributes ->
      defaults = %{"kind" => "class", "access" => [], "annotations" => [], "interfaces" => []}
      key = @package <> name
      Element.new("unit", first.source, key, attributes: Map.merge(defaults, attributes))
    end

    field =
      &%{
        "name" => &1,
        "type" => @package <> &2,
        "generic_type" => &3,
        "annotations" => [autowired]
      }

    order = @package <> "Order"

    generic =
      class.("Crud", %{
        "access" => ["abstract"],
        "type_parameters" => ["T", "H"],
        "fields" => [
          field.("handler", "Handler", @package <> "Handler<T>"),
          field.("own", "Handler", "H")
        ]
      })

    shop = fn name, arguments ->
      class.(name, %{
        "super" => generic.key,
        "generic_super" => generic.key <> arguments,
        "annotations" => [component]
      })
    end

    # A bean that binds the interface's parameter by a generic class of its own.
    base =
      class.("AbstractHandler", %{
        "access" => ["abstract"],
        "type_parameters" => ["E"],
        "interfaces" => [@package <> "Handler"],
        "generic_interfaces" => [@package <> "Handler<E>"]
      })

    audit =
      class.("AuditHandler", %{
        "super" => base.key,
        "generic_super" => base.key <> "<java.lang.String>",
        "annotations" => [component]
      })

    more = [
      generic,
      base,
      audit,
      shop.("Orders", "<#{order},#{@package}InvoiceHandler>"),
      # Without type arguments, all beans of the type that the compiler kept.
      shop.("Raw", "")
    ]

    points = points(elements ++ more)
    all = ["AuditHandler", "InvoiceHandler", "OrderHandler"]
    assert points[{"Orders", "Handler"}] == %{"handler" => ["OrderHandler"]}
    assert points[{"Orders", "InvoiceHandler"}] == %{"own" => ["InvoiceHandler"]}
    assert points[{"Raw", "Handler"}] == %{"handler" => all, "own" => all}
  end

  test "a class without a stereotype has the points that are annotated" do
    assert points()[{"Base", "Notifier"}] == %{"inherited" => ["SmsNotifier"]}
    refute Map.has_key?(points(), {"Base", "Store"})
  end

  test "without a primary bean or a name that fits, the point names all beans of the type" do
    plain = change("SmsNotifier", &Map.update!(&1, "annotations", fn a -> Enum.take(a, 1) end))
    assert points(plain)[{"Client", "Notifier"}]["notifier"] == ["MailNotifier", "SmsNotifier"]

    other = change("Client", &field(&1, "memory", fn f -> %{f | "name" => "other"} end))
    assert points(other)[{"Client", "Store"}]["other"] == ["FileStore", "MemoryStore"]
  end

  test "a qualifier that no bean has leaves the beans open" do
    unknown =
      change("Client", fn a ->
        field(a, "mail", fn f ->
          qualifier = %{"type" => @annotations <> "Qualifier", "values" => %{"value" => "x"}}
          %{f | "annotations" => [hd(f["annotations"]), qualifier]}
        end)
      end)

    assert points(unknown)[{"Client", "Notifier"}]["mail"] == nil
  end

  test "points annotated @Value are no beans" do
    value = %{"type" => @annotations <> "Value", "values" => %{"value" => "${x}"}}

    valued =
      change(
        "Client",
        &field(&1, "memory", fn f -> Map.update!(f, "annotations", fn a -> [value | a] end) end)
      )

    refute Map.has_key?(points(valued)[{"Client", "Store"}], "memory")
  end

  # Spring's rule, written as a list of cases.
  defp expected(typed, point, mode) do
    qualifier = Enum.find_value(point["annotations"], &get_in(&1, ["values", "value"]))
    primary = Enum.filter(typed, & &1.primary)
    named = Enum.filter(typed, &(point["name"] in &1.names))

    cond do
      qualifier -> Enum.filter(typed, &(qualifier in &1.names or qualifier in &1.qualifiers))
      mode == :all or length(typed) < 2 -> typed
      length(primary) == 1 -> primary
      named != [] -> named
      true -> typed
    end
  end

  property "choose/3 follows Spring's rule, in any order of the beans" do
    name = StreamData.member_of(["a", "b", "c", "d"])

    bean =
      StreamData.fixed_map(%{
        names: StreamData.list_of(name, min_length: 1, max_length: 2),
        primary: StreamData.boolean(),
        qualifiers: StreamData.list_of(name, max_length: 1)
      })

    check all(
            typed <- StreamData.uniq_list_of(bean, max_length: 4),
            point_name <- name,
            qualifier <- StreamData.one_of([StreamData.constant(nil), name]),
            mode <- StreamData.member_of([:one, :all])
          ) do
      annotations =
        if qualifier,
          do: [%{"type" => @annotations <> "Qualifier", "values" => %{"value" => qualifier}}],
          else: []

      point = %{"name" => point_name, "annotations" => annotations}
      chosen = Injection.choose(typed, point, mode)

      assert Enum.sort(chosen) == Enum.sort(expected(typed, point, mode))
      assert Enum.sort(Injection.choose(Enum.reverse(typed), point, mode)) == Enum.sort(chosen)
    end
  end

  test "@Resource takes the bean named like the field before a primary one" do
    typed = [%{names: ["a"], primary: true}, %{names: ["b"], primary: false}]
    resource = %{"type" => "jakarta.annotation.Resource", "values" => %{}}
    point = fn annotations -> %{"name" => "b", "annotations" => annotations} end

    assert [%{names: ["a"]}] = Injection.choose(typed, point.([]))
    assert [%{names: ["b"]}] = Injection.choose(typed, point.([resource]))
    named = %{resource | "values" => %{"name" => "a"}}
    assert [%{names: ["a"]}] = Injection.choose(typed, point.([named]))
  end

  test "matches the golden file" do
    actual = canonical(analyze(injection_app_elements()))
    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  property "the order of the elements does not change the result" do
    elements = injection_app_elements()
    expected = canonical(analyze(elements))

    check all(
            shuffled <- StreamData.constant(elements) |> StreamData.map(&Enum.shuffle/1),
            max_runs: 10
          ) do
      assert canonical(analyze(shuffled)) == expected
    end
  end

  defp canonical(c) do
    elements = c.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = c.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)
    Enum.map_join(elements ++ links, &(CanonicalJson.encode!(&1) <> "\n"))
  end
end
