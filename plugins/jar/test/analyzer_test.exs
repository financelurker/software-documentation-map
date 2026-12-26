# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapJar.AnalyzerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import SdmapJar.TestHelper

  alias SdmapJar.Analyzer
  alias SdmapSdk.{Element, Link}
  alias SdmapSpec.CanonicalJson

  doctest SdmapJar.Files

  @golden Path.expand("golden/sample-app.jsonl", __DIR__)
  @shop_golden Path.expand("golden/shop-app.jsonl", __DIR__)
  @shop Path.expand("fixtures/shop-app/shop-app.jar", __DIR__)
  @events_golden Path.expand("golden/events-app.jsonl", __DIR__)
  @events Path.expand("fixtures/events-app/events-app.jar", __DIR__)
  @files_golden Path.expand("golden/file-app.jsonl", __DIR__)
  @files Path.expand("fixtures/file-app/file-app.jar", __DIR__)
  @cli_golden Path.expand("golden/cli-app.jsonl", __DIR__)
  @cli Path.expand("fixtures/cli-app/cli-app.jar", __DIR__)
  @grpc_golden Path.expand("golden/grpc-app.jsonl", __DIR__)
  @grpc Path.expand("fixtures/grpc-app/grpc-app.jar", __DIR__)
  @spring_grpc_golden Path.expand("golden/spring-grpc-app.jsonl", __DIR__)
  @spring_grpc Path.expand("fixtures/spring-grpc-app/spring-grpc-app.jar", __DIR__)
  @grpc_spring_golden Path.expand("golden/grpc-spring-app.jsonl", __DIR__)
  @grpc_spring Path.expand("fixtures/grpc-spring-app/grpc-spring-app.jar", __DIR__)
  @checkout_golden Path.expand("golden/checkout-client.jsonl", __DIR__)
  @checkout Path.expand("fixtures/grpc-shop/checkout-client.jar", __DIR__)
  @lognet_golden Path.expand("golden/lognet-app.jsonl", __DIR__)
  @lognet Path.expand("fixtures/lognet-app/lognet-app.jar", __DIR__)
  @pipelines_golden Path.expand("golden/pipeline-app.jsonl", __DIR__)
  @pipelines Path.expand("fixtures/pipeline-app/pipeline-app.jar", __DIR__)
  @http_clients_golden Path.expand("golden/http-clients-app.jsonl", __DIR__)
  @http_clients Path.expand("fixtures/http-clients-app/http-clients-app.jar", __DIR__)
  @messaging_golden Path.expand("golden/messaging-app.jsonl", __DIR__)
  @messaging Path.expand("fixtures/messaging-app/messaging-app.jar", __DIR__)
  @neo4j_golden Path.expand("golden/neo4j-app.jsonl", __DIR__)
  @neo4j Path.expand("fixtures/neo4j-app/neo4j-app.jar", __DIR__)
  @jdbc_golden Path.expand("golden/jdbc-app.jsonl", __DIR__)
  @jdbc Path.expand("fixtures/jdbc-app/jdbc-app.jar", __DIR__)
  @handed Path.expand("fixtures/handed-app/handed-app.jar", __DIR__)
  @dispatch Path.expand("fixtures/dispatch/dispatch.jar", __DIR__)
  @aspects Path.expand("fixtures/aspects-app/aspects-app.jar", __DIR__)
  @aspects_golden Path.expand("golden/aspects-app.jsonl", __DIR__)
  @injection Path.expand("fixtures/injection-app/injection-app.jar", __DIR__)
  @injection_golden Path.expand("golden/injection-app.jsonl", __DIR__)
  @web_aspects Path.expand("fixtures/web-aspects-app/web-aspects-app.jar", __DIR__)
  @web_aspects_golden Path.expand("golden/web-aspects-app.jsonl", __DIR__)
  @security Path.expand("fixtures/security-app/security-app.jar", __DIR__)
  @security_golden Path.expand("golden/security-app.jsonl", __DIR__)
  @security5 Path.expand("fixtures/security5-app/security5-app.jar", __DIR__)
  @mvc Path.expand("fixtures/mvc-app/mvc-app.jar", __DIR__)
  @mvc_golden Path.expand("golden/mvc-app.jsonl", __DIR__)
  @security5_golden Path.expand("golden/security5-app.jsonl", __DIR__)
  @aop Path.expand("fixtures/aop-app/aop-app.jar", __DIR__)
  @aop_golden Path.expand("golden/aop-app.jsonl", __DIR__)
  @callbacks Path.expand("fixtures/callbacks-app/callbacks-app.jar", __DIR__)
  @callbacks_golden Path.expand("golden/callbacks-app.jsonl", __DIR__)
  @copies Path.expand("fixtures/copies/copies.jar", __DIR__)
  @library Path.expand("fixtures/library/library.jar", __DIR__)
  @library_plain Path.expand("fixtures/library/library-plain.jar", __DIR__)

  # The contribution in a canonical, diff-friendly form: one JSON value per
  # line, elements by id, links by from, type and to, as in a map.
  defp canonical(contribution) do
    elements = contribution.elements |> Enum.sort_by(& &1.id) |> Enum.map(&Element.to_json/1)
    links = contribution.links |> Enum.sort_by(&Link.sort_key/1) |> Enum.map(&Link.to_json/1)

    diagnostics =
      for d <- contribution.diagnostics do
        %{
          "severity" => Atom.to_string(d.severity),
          "code" => Atom.to_string(d.code),
          "message" => d.message,
          "location" => d.location
        }
      end

    Enum.map_join(elements ++ links ++ diagnostics, &(CanonicalJson.encode!(&1) <> "\n"))
  end

  test "matches the golden file for the sample app" do
    {:ok, contribution} = Analyzer.analyze(input(fixture()))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@golden, actual)

    assert actual == File.read!(@golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the shop app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@shop)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@shop_golden, actual)

    assert actual == File.read!(@shop_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the events app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@events)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@events_golden, actual)

    assert actual == File.read!(@events_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Neo4j app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@neo4j)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@neo4j_golden, actual)

    assert actual == File.read!(@neo4j_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the JDBC app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@jdbc)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@jdbc_golden, actual)

    assert actual == File.read!(@jdbc_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the aspects app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@aspects)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@aspects_golden, actual)

    assert actual == File.read!(@aspects_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the injection app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@injection)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@injection_golden, actual)

    assert actual == File.read!(@injection_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the web aspects app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@web_aspects)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@web_aspects_golden, actual)

    assert actual == File.read!(@web_aspects_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the security app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@security)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@security_golden, actual)

    assert actual == File.read!(@security_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Spring Security 5 app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@security5)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@security5_golden, actual)

    assert actual == File.read!(@security5_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Spring MVC app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@mvc)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@mvc_golden, actual)

    assert actual == File.read!(@mvc_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Spring AOP app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@aop)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@aop_golden, actual)

    assert actual == File.read!(@aop_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the JPA callbacks app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@callbacks)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@callbacks_golden, actual)

    assert actual == File.read!(@callbacks_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the pipeline app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@pipelines)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@pipelines_golden, actual)

    assert actual == File.read!(@pipelines_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the HTTP clients app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@http_clients)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@http_clients_golden, actual)

    assert actual == File.read!(@http_clients_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the messaging app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@messaging)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@messaging_golden, actual)

    assert actual == File.read!(@messaging_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the file app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@files)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@files_golden, actual)

    assert actual == File.read!(@files_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the command line app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@cli)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@cli_golden, actual)

    assert actual == File.read!(@cli_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the Spring gRPC app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@spring_grpc)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@spring_grpc_golden, actual)

    assert actual == File.read!(@spring_grpc_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the shop's checkout client" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@checkout)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@checkout_golden, actual)

    assert actual == File.read!(@checkout_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the grpc-spring app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@grpc_spring)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@grpc_spring_golden, actual)

    assert actual == File.read!(@grpc_spring_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the LogNet app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@lognet)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@lognet_golden, actual)

    assert actual == File.read!(@lognet_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "matches the golden file for the gRPC app" do
    {:ok, contribution} = Analyzer.analyze(input(File.read!(@grpc)))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@grpc_golden, actual)

    assert actual == File.read!(@grpc_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  for {name, jar} <- [{"library", @library}, {"library-plain", @library_plain}] do
    @tag jar: jar, golden: Path.expand("golden/#{name}.jsonl", __DIR__)
    test "matches the golden file for #{name}.jar", %{jar: jar, golden: golden} do
      {:ok, contribution} = Analyzer.analyze(input(File.read!(jar)))
      actual = canonical(contribution)

      if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(golden, actual)

      assert actual == File.read!(golden),
             "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
    end
  end

  # The java contracts of a contribution by address, with their attribute
  # `java`, and the keys of the methods that expose them.
  defp api(contribution) do
    by_id = Map.new(contribution.elements, &{&1.id, &1})

    exposers =
      for %Link{type: "exposes"} = l <- contribution.links,
          into: %{},
          do: {l.to, by_id[l.from].key}

    for %Element{type: "operation"} = e <- contribution.elements,
        e.attributes["contract"]["technology"] == "java",
        into: %{} do
      {e.attributes["contract"]["address"], {e.attributes["java"], exposers[e.id]}}
    end
  end

  test "emits the public API as java contracts, exposed by their methods" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@library)))
    api = api(c)

    assert api |> Map.keys() |> Enum.sort() == [
             "io.sdmap.lib.Greeter#<init>(Ljava/lang/String;)V",
             "io.sdmap.lib.Greeter#create()Lio/sdmap/lib/Greeter;",
             "io.sdmap.lib.Greeter#greet(Ljava/lang/String;)Ljava/lang/String;",
             "io.sdmap.lib.Greeter#greet(Ljava/util/List;)Ljava/lang/String;",
             "io.sdmap.lib.Greeter#hello()Ljava/lang/String;",
             "io.sdmap.lib.Greeter#prefix()Ljava/lang/String;",
             "io.sdmap.lib.Greeter$Options#<init>()V",
             "io.sdmap.lib.Greeter$Options#loud()Z",
             "io.sdmap.lib.Sealed#<init>()V",
             "io.sdmap.lib.Sealed#size()I",
             "io.sdmap.lib.Shape#area()D",
             "io.sdmap.lib.Shape#describe()Ljava/lang/String;",
             "io.sdmap.lib.Version#<init>()V",
             "io.sdmap.lib.Version#compareTo(Lio/sdmap/lib/Version;)I",
             "io.sdmap.lib.internal.Helper#<init>()V",
             "io.sdmap.lib.internal.Helper#help()Ljava/lang/String;",
             "io.sdmap.lib.spi.Plugin#start()V"
           ]

    # Each contract is exposed by the method of the same key.
    for {address, {_java, method}} <- api, do: assert(method == address)

    assert {%{"access" => "protected", "exported" => true}, _} =
             api["io.sdmap.lib.Greeter#prefix()Ljava/lang/String;"]

    assert {%{"static" => true, "exported" => false}, _} =
             api["io.sdmap.lib.internal.Helper#help()Ljava/lang/String;"]

    assert {%{"deprecated" => true}, _} = api["io.sdmap.lib.Greeter#hello()Ljava/lang/String;"]
    # Exported to one module only: not exported to all.
    assert {%{"exported" => false}, _} = api["io.sdmap.lib.spi.Plugin#start()V"]

    op = Enum.find(c.elements, &(&1.name == "Greeter.greet(String)"))

    assert op.key ==
             "java io.sdmap:library io.sdmap.lib.Greeter#greet(Ljava/lang/String;)Ljava/lang/String;"

    assert op.attributes["contract"]["namespace"] == "io.sdmap:library"
    assert op.layers == ["java"]
    assert Enum.find(c.elements, &(&1.type == "artifact")).attributes["module"] == "io.sdmap.lib"
  end

  test "leaves out exported without a module descriptor" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@library_plain)))
    api = api(c)
    assert map_size(api) == 17
    refute Enum.any?(api, fn {_, {java, _}} -> Map.has_key?(java, "exported") end)
    refute Map.has_key?(Enum.find(c.elements, &(&1.type == "artifact")).attributes, "module")
  end

  test "an application offers its API too" do
    {:ok, c} = Analyzer.analyze(input(fixture()))

    assert {%{"access" => "public"}, _} =
             api(c)[
               "io.sdmap.sample.owner.OwnerService#<init>(Lio/sdmap/sample/owner/OwnerRepository;)V"
             ]
  end

  test "reports a broken module descriptor and keeps the API without exported" do
    jar = File.read!(@library)
    {:ok, entries, _} = SdmapJavaArchive.Zip.entries(jar)

    files =
      for e <- entries do
        {:ok, content} = SdmapJavaArchive.Zip.read(jar, e)
        {e.name, if(e.name == "module-info.class", do: "broken", else: content)}
      end

    {:ok, c} = Analyzer.analyze(input(zip(files)))

    assert [%{code: :skipped_entry, location: %{"entry" => "module-info.class"}}] =
             c.diagnostics

    assert map_size(api(c)) == 17
    refute Enum.any?(api(c), fn {_, {java, _}} -> Map.has_key?(java, "exported") end)
  end

  test "takes the module descriptor of the highest version of a multi-release JAR" do
    jar = File.read!(@library)
    {:ok, entries, _} = SdmapJavaArchive.Zip.entries(jar)

    files =
      Enum.flat_map(entries, fn e ->
        {:ok, content} = SdmapJavaArchive.Zip.read(jar, e)

        if e.name == "module-info.class",
          do: [
            {"META-INF/versions/9/module-info.class", "broken"},
            {"META-INF/versions/11/module-info.class", content}
          ],
          else: [{e.name, content}]
      end)

    {:ok, c} = Analyzer.analyze(input(zip(files)))
    assert c.diagnostics == []
    assert {%{"exported" => true}, _} = api(c)["io.sdmap.lib.Sealed#size()I"]
  end

  test "links classes whose fields code copies into each other, with the fields and methods" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@copies)))
    keys = Map.new(c.elements, &{&1.id, &1.key})

    copies =
      for %Link{type: "copies"} = l <- c.links,
          do: {keys[l.from], keys[l.to], l.attributes}

    mapper = "io.sdmap.copies.Mapper#"

    assert Enum.sort(copies) == [
             {"io.sdmap.copies.Customer", "io.sdmap.copies.CustomerDto",
              %{
                "fields" => [
                  %{
                    "from" => "created",
                    "to" => "created",
                    "via" => "java.lang.String#valueOf(Ljava/lang/Object;)Ljava/lang/String;"
                  },
                  %{"from" => "id", "to" => "id"},
                  %{"from" => "name", "to" => "fullName"},
                  %{"from" => "total", "to" => "total"},
                  %{"from" => "visits", "to" => "visits"}
                ],
                "methods" => [
                  mapper <>
                    "conditional(Lio/sdmap/copies/Customer;Lio/sdmap/copies/CustomerDto;)V",
                  mapper <> "toDto(Lio/sdmap/copies/Customer;)Lio/sdmap/copies/CustomerDto;",
                  mapper <>
                    "viaVariable(Lio/sdmap/copies/Customer;Lio/sdmap/copies/CustomerDto;)V"
                ]
              }},
             # The canonical constructor of the record stores each parameter.
             {"io.sdmap.copies.Customer", "io.sdmap.copies.CustomerView",
              %{
                "fields" => [%{"from" => "id", "to" => "id"}, %{"from" => "name", "to" => "name"}],
                "methods" => [
                  mapper <> "toView(Lio/sdmap/copies/Customer;)Lio/sdmap/copies/CustomerView;"
                ]
              }}
           ]
  end

  test "marks fluent setters that return self() or add an element, and what constructors store" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@copies)))
    by_key = Map.new(c.elements, &{&1.key, &1.attributes})
    b = "io.sdmap.copies.Builders$"

    assert by_key[b <> "PartBuilder#id(Ljava/lang/String;)Lio/sdmap/copies/Builders$PartBuilder;"][
             "fluent"
           ] == %{"name" => "id"}

    refute Map.has_key?(
             by_key[
               b <> "OddBuilder#name(Ljava/lang/String;)Lio/sdmap/copies/Builders$OddBuilder;"
             ],
             "fluent"
           )

    assert by_key[
             b <> "TagsBuilder#tag(Ljava/lang/String;)Lio/sdmap/copies/Builders$TagsBuilder;"
           ]["fluent"] == %{"name" => "tags", "adds" => true}

    assert by_key[b <> "Pair#<init>(Ljava/lang/String;Ljava/lang/String;)V"]["stores"] == [
             %{"parameter" => 0, "name" => "left"}
           ]
  end

  # The calls links of a contribution as {from, to, attributes}, by keys.
  defp calls_by_key(contribution) do
    keys = Map.new(contribution.elements, &{&1.id, &1.key})

    for %Link{type: "calls"} = l <- contribution.links,
        into: MapSet.new(),
        do: {keys[l.from], keys[l.to], l.attributes}
  end

  test "resolves calls as the JVM does and marks those that may be dispatched" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@dispatch)))
    calls = calls_by_key(c)

    run =
      "io.sdmap.dispatch.Client#run(Lio/sdmap/dispatch/Greeting;Lio/sdmap/dispatch/Polite;" <>
        "Lio/sdmap/dispatch/Fixed;Lio/sdmap/dispatch/Both;Lio/sdmap/dispatch/Product;)Ljava/lang/String;"

    from_run =
      for {^run, to, attributes} <- calls,
          do: {to, attributes["order"], attributes["dispatch"]}

    assert Enum.sort_by(from_run, &elem(&1, 1)) == [
             # A method reference of kind REF_invokeVirtual.
             {"io.sdmap.dispatch.Polite#text()Ljava/lang/String;", 0, true},
             # invokeinterface of an abstract interface method.
             {"io.sdmap.dispatch.Greeting#text()Ljava/lang/String;", 1, true},
             # Polite.shout() is the default method of Greeting.
             {"io.sdmap.dispatch.Greeting#shout()Ljava/lang/String;", 2, true},
             # A method of a final class.
             {"io.sdmap.dispatch.Fixed#value()Ljava/lang/String;", 3, nil},
             # Both.hello(): the default method of the more specific interface.
             {"io.sdmap.dispatch.WarmHello#hello()Ljava/lang/String;", 4, true},
             # Product.label(): declared in its super class.
             {"io.sdmap.dispatch.LabelBase#label()Ljava/lang/String;", 5, true},
             # A private method (invokevirtual since Java 11) and a static one.
             {"io.sdmap.dispatch.Client#helper()Ljava/lang/String;", 6, nil},
             {"io.sdmap.dispatch.Client#twice(Ljava/lang/String;)Ljava/lang/String;", 7, nil}
           ]

    # super.text() is invokespecial: never dispatched.
    assert {"io.sdmap.dispatch.Loud#text()Ljava/lang/String;",
            "io.sdmap.dispatch.Polite#text()Ljava/lang/String;", %{"order" => 0}} in calls

    # A default method calling an abstract one of its own interface.
    assert {"io.sdmap.dispatch.Greeting#shout()Ljava/lang/String;",
            "io.sdmap.dispatch.Greeting#text()Ljava/lang/String;",
            %{"order" => 0, "dispatch" => true}} in calls

    assert c.diagnostics == []

    # The control flow names the methods as the calls links do.
    run_element = Enum.find(c.elements, &(&1.key == run))

    flow_calls =
      for %{"kind" => "call"} = n <- run_element.attributes["control_flow"]["nodes"],
          do: {n["method"], n["dispatch"]}

    assert {"io.sdmap.dispatch.Greeting#shout()Ljava/lang/String;", true} in flow_calls
    assert {"io.sdmap.dispatch.LabelBase#label()Ljava/lang/String;", true} in flow_calls
    assert {"io.sdmap.dispatch.Fixed#value()Ljava/lang/String;", nil} in flow_calls
    # A method reference stands for a call of the method it names, and so
    # does the call of `Supplier.get()` that runs it.
    refute {"java.util.function.Supplier#get()Ljava/lang/Object;", nil} in flow_calls
    assert {"io.sdmap.dispatch.Polite#text()Ljava/lang/String;", true} in flow_calls

    # The class the call names, where the method it resolves to is declared
    # above it: Product.label() resolves to LabelBase.label().
    receivers =
      for %{"kind" => "call", "receiver" => r} = n <-
            run_element.attributes["control_flow"]["nodes"],
          do: {n["method"], r}

    assert receivers == [
             {"io.sdmap.dispatch.Greeting#shout()Ljava/lang/String;", "io.sdmap.dispatch.Polite"},
             {"io.sdmap.dispatch.WarmHello#hello()Ljava/lang/String;", "io.sdmap.dispatch.Both"},
             {"io.sdmap.dispatch.LabelBase#label()Ljava/lang/String;",
              "io.sdmap.dispatch.Product"}
           ]
  end

  @external_app Path.expand("fixtures/external/external-app.jar", __DIR__)
  @external_api Path.expand("fixtures/external/external-api.jar", __DIR__)
  @charge "io.sdmap.ext.api.Gateway#charge(Ljava/lang/String;)Ljava/lang/String;"
  @buy "io.sdmap.ext.app.Shop#buy(Ljava/lang/String;)Ljava/lang/String;"

  test "links calls of a bundled library's interface to the classes that implement it" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@external_app)))
    by_id = Map.new(c.elements, &{&1.id, &1})
    gateway = Enum.find(c.elements, &(&1.key == "io.sdmap.ext.api.Gateway"))

    assert gateway.type == "unit"
    assert gateway.attributes == %{"kind" => "interface"}
    assert by_id[gateway.parent].type == "library"

    charge = Enum.find(c.elements, &(&1.key == @charge))
    assert charge.parent == gateway.id
    assert charge.attributes["inherited"] == ["io.sdmap.ext.api.Gateway"]

    assert {@buy, @charge, %{"order" => 0, "dispatch" => true}} in calls_by_key(c)

    implementations =
      for %Link{type: "implements", to: to, from: from} <- c.links,
          to == charge.id,
          do: by_id[from].key

    assert Enum.sort(implementations) == [
             "io.sdmap.ext.app.CardGateway#charge(Ljava/lang/String;)Ljava/lang/String;",
             "io.sdmap.ext.app.CashGateway#charge(Ljava/lang/String;)Ljava/lang/String;"
           ]
  end

  test "leads calls of a library's interface to another source that holds it" do
    sources = [{"api", File.read!(@external_api)}, {"app", File.read!(@external_app)}]
    {:ok, c} = Analyzer.analyze(inputs(sources))
    by_id = Map.new(c.elements, &{&1.id, &1})

    assert [%{source: "api"} = gateway] =
             Enum.filter(c.elements, &(&1.key == "io.sdmap.ext.api.Gateway"))

    assert [%{source: "api"} = charge] = Enum.filter(c.elements, &(&1.key == @charge))
    assert charge.parent == gateway.id

    assert [{"app", "api"}] =
             for(
               %Link{type: "calls", to: to, from: from} <- c.links,
               to == charge.id,
               do: {by_id[from].source, by_id[to].source}
             )

    assert 2 == Enum.count(c.links, &(&1.type == "implements" and &1.to == charge.id))
    assert Enum.all?(c.links, &(Map.has_key?(by_id, &1.from) and Map.has_key?(by_id, &1.to)))
  end

  @core {"core", File.read!(Path.expand("fixtures/modules/modules-core.jar", __DIR__))}
  @web {"web", File.read!(Path.expand("fixtures/modules/modules-web.jar", __DIR__))}
  @modules_golden Path.expand("golden/modules.jsonl", __DIR__)
  @show "io.sdmap.modules.web.NoticeController#show(Ljava/lang/String;)Ljava/lang/String;"
  @find "io.sdmap.modules.core.Notices#find(Ljava/lang/String;)Lio/sdmap/modules/core/Notice;"
  @title "io.sdmap.modules.core.Notice#getTitle()Ljava/lang/String;"
  @stamp "io.sdmap.modules.core.Base#stamp(Ljava/lang/String;)Ljava/lang/String;"
  @page "io.sdmap.modules.core.Base#page(Ljava/lang/String;)Ljava/lang/String;"
  @seen "#seen(Ljava/lang/String;)V"

  # The links of a type, as the source and key of both ends.
  defp ends(contribution, type) do
    by_id = Map.new(contribution.elements, &{&1.id, {&1.source, &1.key}})
    for %Link{type: ^type} = l <- contribution.links, do: {by_id[l.from], by_id[l.to]}
  end

  test "matches the golden file for the two modules" do
    {:ok, contribution} = Analyzer.analyze(inputs([@core, @web]))
    actual = canonical(contribution)

    if System.get_env("SDMAP_UPDATE_GOLDEN") == "1", do: File.write!(@modules_golden, actual)

    assert actual == File.read!(@modules_golden),
           "golden file differs; run with SDMAP_UPDATE_GOLDEN=1 to update it and review the diff"
  end

  test "links calls to the methods of another source, in the order of the code" do
    {:ok, c} = Analyzer.analyze(inputs([@core, @web]))

    assert c |> calls_by_key() |> Enum.filter(&(elem(&1, 0) == @show)) |> Enum.sort() == [
             {@show, @page, %{"order" => 3, "dispatch" => true}},
             {@show, @stamp, %{"order" => 2}},
             {@show, @title, %{"order" => 1, "dispatch" => true}},
             {@show, @find, %{"order" => 0, "dispatch" => true}}
           ]

    assert {{"web", @show}, {"core", @find}} in ends(c, "calls")
    show = Enum.find(c.elements, &(&1.key == @show))

    assert for(
             %{"kind" => "call"} = node <- show.attributes["control_flow"]["nodes"],
             do: Map.take(node, ["method", "dispatch", "receiver"])
           ) == [
             %{"method" => @find, "dispatch" => true},
             %{"method" => @title, "dispatch" => true},
             %{"method" => @stamp},
             %{
               "method" => @page,
               "dispatch" => true,
               "receiver" => "io.sdmap.modules.web.NoticeController"
             }
           ]
  end

  test "leaves out an inherited method that another source declares" do
    {:ok, alone} = Analyzer.analyze(inputs([@web]))
    {:ok, c} = Analyzer.analyze(inputs([@core, @web]))
    inherited = String.replace(@page, "core.Base", "web.NoticeController")

    assert Enum.any?(alone.elements, &(&1.key == inherited))
    refute Enum.any?(c.elements, &is_map_key(&1.attributes, "inherited"))
    assert Enum.all?(c.links, &(&1.from != &1.to))
  end

  test "links a method to the method of another source that it implements" do
    {:ok, c} = Analyzer.analyze(inputs([@core, @web]))

    assert {{"web", "io.sdmap.modules.web.LogAudit" <> @seen},
            {"core", "io.sdmap.modules.core.Audit" <> @seen}} in ends(c, "implements")
  end

  test "a class that several sources hold counts for the first source by id" do
    {_, core} = @core
    {:ok, c} = Analyzer.analyze(inputs([@web, {"b", core}, {"a", core}]))

    sources =
      for {{"web", _}, {source, _}} <- ends(c, "calls") ++ ends(c, "implements"),
          uniq: true,
          do: source

    assert sources == ["a"]
  end

  test "the result does not depend on the order of the sources" do
    sources = [@core, @web, {"copy", elem(@core, 1)}]

    [first | others] =
      for a <- sources, b <- sources -- [a], c <- sources -- [a, b] do
        {:ok, contribution} = Analyzer.analyze(inputs([a, b, c]))
        canonical(contribution)
      end

    assert Enum.all?(others, &(&1 == first))
  end

  test "names the class bodies of enum constants after the constants" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@external_app)))

    names =
      for %{type: "unit", key: "io.sdmap.ext.app.Op" <> _} = e <- c.elements,
          do: {e.key, e.name}

    assert Enum.sort(names) == [
             {"io.sdmap.ext.app.Op", "Op"},
             {"io.sdmap.ext.app.Op$1", "ADD"},
             {"io.sdmap.ext.app.Op$2", "SUB"}
           ]
  end

  test "marks no lambda body as dispatched, and links bridges to the method they call" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@dispatch)))
    calls = calls_by_key(c)

    run =
      Enum.find(
        c.elements,
        &(&1.key ==
            "io.sdmap.dispatch.Callbacks#run(Lio/sdmap/dispatch/Handler;Lio/sdmap/dispatch/Greeting;)V")
      )

    flow_calls =
      for %{"kind" => "call"} = n <- run.attributes["control_flow"]["nodes"],
          do: {n["method"], n["lambda"], n["dispatch"]}

    assert {"io.sdmap.dispatch.Handler#handle(Ljava/lang/Object;)V", nil, true} in flow_calls

    # The lambda where it is made, and the call that runs it.
    assert [{body, true, nil}, {body, nil, nil}] =
             Enum.filter(flow_calls, fn {m, _, _} -> String.contains?(m, "#lambda$") end)

    # The bridge of TextHandler implements Handler.handle(Object) and calls
    # handle(String), which a sub class could override.
    bridge = "io.sdmap.dispatch.TextHandler#handle(Ljava/lang/Object;)V"
    assert "bridge" in Enum.find(c.elements, &(&1.key == bridge)).attributes["access"]

    assert {bridge, "io.sdmap.dispatch.TextHandler#handle(Ljava/lang/String;)V",
            %{"order" => 0, "dispatch" => true}} in calls
  end

  test "links each method to the methods it overrides or implements" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@dispatch)))
    keys = Map.new(c.elements, &{&1.id, &1.key |> String.split("(") |> hd()})

    links =
      for %Link{type: type} = l <- c.links,
          type in ["overrides", "implements"],
          do: {type, keys[l.from], keys[l.to], l.attributes}

    assert Enum.sort(links) == [
             # Implementing methods without code: abstract interface methods.
             {"implements", "io.sdmap.dispatch.Casual#text", "io.sdmap.dispatch.Greeting#text",
              %{}},
             # Product implements Labeled with the method it inherits.
             {"implements", "io.sdmap.dispatch.LabelBase#label",
              "io.sdmap.dispatch.Labeled#label", %{"via" => ["io.sdmap.dispatch.Product"]}},
             # Lambdas and a method reference implement interface methods of
             # the artifact, also one inherited from a library type. A method
             # reference to a method that implements it already (polite::text)
             # adds nothing, nor does one to a JDK method (String::trim).
             {"implements", "io.sdmap.dispatch.Lambdas#lambda$consumer$1",
              "io.sdmap.dispatch.MyConsumer#accept", %{"lambda" => true}},
             {"implements", "io.sdmap.dispatch.Lambdas#lambda$lambda$0",
              "io.sdmap.dispatch.Greeting#text", %{"lambda" => true}},
             {"implements", "io.sdmap.dispatch.Lambdas#name", "io.sdmap.dispatch.Greeting#text",
              %{"lambda" => true}},
             # The nearest: Polite.text, and Greeting.text through Polite.
             {"implements", "io.sdmap.dispatch.Loud#text", "io.sdmap.dispatch.Greeting#text",
              %{}},
             # The bridge accept(Object) implements a method of a library
             # interface that MyConsumer inherits.
             {"implements", "io.sdmap.dispatch.MyConsumerImpl#accept",
              "io.sdmap.dispatch.MyConsumer#accept", %{}},
             {"implements", "io.sdmap.dispatch.Polite#text", "io.sdmap.dispatch.Greeting#text",
              %{}},
             # The bridge handle(Object) of a generic interface.
             {"implements", "io.sdmap.dispatch.TextHandler#handle",
              "io.sdmap.dispatch.Handler#handle", %{}},
             # The bridge get(int) overrides a method of a library super
             # class that Words inherits.
             {"overrides", "io.sdmap.dispatch.Letters#get", "io.sdmap.dispatch.Words#get", %{}},
             # Overriding methods with code: a class's method, a default method.
             {"overrides", "io.sdmap.dispatch.Loud#text", "io.sdmap.dispatch.Polite#text", %{}},
             {"overrides", "io.sdmap.dispatch.WarmHello#hello", "io.sdmap.dispatch.Hello#hello",
              %{}}
           ]
  end

  test "adds the methods that calls name and library types declare" do
    {:ok, c} = Analyzer.analyze(input(File.read!(@dispatch)))
    by_key = Map.new(c.elements, &{&1.key, &1})
    calls = calls_by_key(c)

    accept = by_key["io.sdmap.dispatch.MyConsumer#accept(Ljava/lang/Object;)V"]
    assert accept.parent == by_key["io.sdmap.dispatch.MyConsumer"].id
    assert accept.name == "accept(Object)"

    assert accept.attributes == %{
             "kind" => "method",
             "descriptor" => "(Ljava/lang/Object;)V",
             "parameters" => ["java.lang.Object"],
             "returns" => "void",
             "inherited" => ["java.util.function.Consumer"]
           }

    get = by_key["io.sdmap.dispatch.Words#get(I)Ljava/lang/Object;"]
    assert get.attributes["inherited"] == ["java.util.AbstractList"]

    run =
      "io.sdmap.dispatch.Inherited#run(Lio/sdmap/dispatch/MyConsumer;Lio/sdmap/dispatch/Words;)" <>
        "Ljava/lang/String;"

    assert {run, accept.key, %{"order" => 0, "dispatch" => true}} in calls
    assert {run, get.key, %{"order" => 1, "dispatch" => true}} in calls

    flow_calls =
      for %{"kind" => "call"} = n <- by_key[run].attributes["control_flow"]["nodes"],
          do: {n["method"], n["dispatch"]}

    assert {accept.key, true} in flow_calls

    # Only methods that calls name: Words.size() is not called.
    refute Map.has_key?(by_key, "io.sdmap.dispatch.Words#size()I")
    # A method of a JDK type itself stays outside the map.
    refute Enum.any?(c.elements, &String.starts_with?(&1.key, "java."))
  end

  test "applies when there is a jar source" do
    input = input(fixture())
    assert Analyzer.applies?(input)
    refute Analyzer.applies?(%{input | sources: Enum.map(input.sources, &%{&1 | type: "other"})})
  end

  test "finds the artifact, its library, and the Java structure" do
    {:ok, c} = Analyzer.analyze(input(fixture()))
    by_key = Map.new(c.elements, &{{&1.type, &1.key}, &1})

    artifact = by_key[{"artifact", "artifact"}]
    assert artifact.name == "sample-app 0.1.0"
    assert artifact.attributes["layout"] == "spring-boot"
    assert artifact.attributes["start_class"] == "io.sdmap.sample.SampleApplication"

    lib = by_key[{"library", "pkg:maven/io.sdmap/greeting-lib@1.0.0"}]
    assert lib.parent == artifact.id
    assert lib.layers == ["libraries"]

    status = by_key[{"unit", "io.sdmap.sample.owner.Owner$Status"}]
    assert status.name == "Status"
    assert status.parent == by_key[{"unit", "io.sdmap.sample.owner.Owner"}].id

    # Library classes are not part of the artifact's own structure.
    refute Map.has_key?(by_key, {"unit", "io.sdmap.greeting.Greeter"})

    show = by_key[{"function", "io.sdmap.sample.owner.OwnerController#show(J)Ljava/lang/String;"}]

    welcome =
      by_key[{"function", "io.sdmap.sample.owner.OwnerService#welcome(J)Ljava/lang/String;"}]

    assert show.name == "show(long)"
    assert Link.new("calls", show.id, welcome.id, %{"order" => 0, "dispatch" => true}) in c.links

    # welcome calls findById, then its lambda body: ranked in code order.
    find =
      by_key[
        {"function", "io.sdmap.sample.owner.OwnerRepository#findById(J)Ljava/util/Optional;"}
      ]

    calls = for %Link{type: "calls", from: from} = l <- c.links, from == welcome.id, do: l

    assert [%Link{to: to, attributes: %{"order" => 0}}, %Link{attributes: %{"order" => 1}}] =
             Enum.sort_by(calls, & &1.attributes["order"])

    assert to == find.id

    # Every caller's ranks are 0, 1, 2, … without gaps.
    for {_from, links} <-
          c.links |> Enum.filter(&(&1.type == "calls")) |> Enum.group_by(& &1.from) do
      assert links |> Enum.map(& &1.attributes["order"]) |> Enum.sort() ==
               Enum.to_list(0..(length(links) - 1))
    end
  end

  test "adds generic types and parameter names where the class files have them" do
    {:ok, c} = Analyzer.analyze(input(fixture()))
    by_key = Map.new(c.elements, &{{&1.type, &1.key}, &1})

    find =
      by_key[
        {"function", "io.sdmap.sample.owner.OwnerRepository#findById(J)Ljava/util/Optional;"}
      ]

    assert find.attributes["returns"] == "java.util.Optional"
    assert find.attributes["generic_returns"] == "java.util.Optional<io.sdmap.sample.owner.Owner>"
    assert find.attributes["parameter_names"] == ["id"]
    # A generic form only where it says more than the erased one.
    refute Map.has_key?(find.attributes, "generic_parameters")

    repository = by_key[{"unit", "io.sdmap.sample.owner.OwnerRepository"}]
    owners = Enum.find(repository.attributes["fields"], &(&1["name"] == "owners"))
    assert owners["type"] == "java.util.List"
    assert owners["generic_type"] == "java.util.List<io.sdmap.sample.owner.Owner>"

    status = by_key[{"unit", "io.sdmap.sample.owner.Owner$Status"}]
    refute Enum.any?(status.attributes["fields"], &Map.has_key?(&1, "generic_type"))
  end

  test "the result does not depend on parallelism" do
    in1 = input(fixture())
    {:ok, a} = Analyzer.analyze(in1, max_concurrency: 1)
    {:ok, b} = Analyzer.analyze(in1, max_concurrency: 16)
    assert canonical(a) == canonical(b)
  end

  test "reports its progress over the sources and their classes and libraries; the result does not depend on it" do
    test = self()
    in1 = input(fixture())
    progress = fn done, total, unit -> send(test, {:progress, done, total, unit}) end

    nested = fn name ->
      fn done, total, unit -> send(test, {:nested, name, done, total, unit}) end
    end

    {:ok, a} = Analyzer.analyze(%{in1 | progress: progress, nested: nested}, max_concurrency: 4)
    {:ok, b} = Analyzer.analyze(in1, max_concurrency: 4)
    assert canonical(a) == canonical(b)

    {:messages, ms} = Process.info(self(), :messages)

    assert for({:progress, d, t, u} <- ms, do: {d, t, u}) == [
             {0, 1, "sources"},
             {1, 1, "sources"}
           ]

    calls = for {:nested, "app", d, t, u} <- ms, do: {d, t, u}
    assert [{_, total, "classes and libraries"} | _] = calls
    assert Enum.all?(calls, fn {_, t, u} -> t == total and u == "classes and libraries" end)

    dones = Enum.map(calls, &elem(&1, 0))
    assert dones == Enum.sort(dones) and List.last(dones) == total
    assert length(calls) <= 101
  end

  test "skips a broken class file with a warning and keeps the rest" do
    jar = fixture()
    {:ok, entries, _} = SdmapJavaArchive.Zip.entries(jar)

    files =
      for e <- entries do
        {:ok, content} = SdmapJavaArchive.Zip.read(jar, e)
        content = if String.ends_with?(e.name, "OwnerApi.class"), do: "broken", else: content
        {e.name, content}
      end

    {:ok, c} = Analyzer.analyze(input(zip(files)))

    assert [
             %{
               severity: :warning,
               code: :invalid_class_file,
               location: %{"entry" => "BOOT-INF/classes/io/sdmap/sample/owner/OwnerApi.class"}
             }
           ] = c.diagnostics

    assert Enum.any?(c.elements, &(&1.key == "io.sdmap.sample.owner.OwnerService"))
    refute Enum.any?(c.elements, &(&1.key == "io.sdmap.sample.owner.OwnerApi"))
  end

  test "names a method whose control flow is cut" do
    jar =
      File.read!(
        Path.expand(
          "../../../libs/java_archive/test/fixtures/control-flow/control-flow.jar",
          __DIR__
        )
      )

    {:ok, c} = Analyzer.analyze(input(jar))

    assert [%{severity: :warning, message: message, location: %{"method" => method}}] =
             Enum.filter(c.diagnostics, &(&1.code == :truncated_control_flow))

    assert method == "io.sdmap.flow.Huge#run()V"
    assert message =~ "only the first 5000"
  end

  test "reports an unreadable JAR as an error of its source only" do
    {:ok, c} = Analyzer.analyze(input("not a jar"))
    assert c.elements == []
    assert [%{severity: :error, code: :invalid_jar}] = c.diagnostics
  end

  test "records the manifest's main class, start class and Spring Boot version" do
    manifest =
      "Manifest-Version: 1.0\r\nMain-Class: org.springframework.boot.loader.JarLauncher\r\n" <>
        "Start-Class: org.example.App\r\nSpring-Boot-Version: 2.1.4.RELEASE\r\n\r\n"

    {:ok, c} = Analyzer.analyze(input(zip([{"META-INF/MANIFEST.MF", manifest}])))
    artifact = Enum.find(c.elements, &(&1.type == "artifact"))

    assert Map.take(artifact.attributes, ["main_class", "start_class", "spring_boot_version"]) ==
             %{
               "main_class" => "org.springframework.boot.loader.JarLauncher",
               "start_class" => "org.example.App",
               "spring_boot_version" => "2.1.4.RELEASE"
             }
  end

  test "takes the coordinates from Spring Boot's build information without a pom.properties" do
    info =
      "#Properties\nbuild.artifact=orders\nbuild.group=org.example\nbuild.name=orders\n" <>
        "build.version=2.0.1\n"

    artifact = fn files ->
      {:ok, c} = Analyzer.analyze(input(zip(files)))
      Enum.find(c.elements, &(&1.type == "artifact")).attributes
    end

    boot = [{"BOOT-INF/classes/META-INF/build-info.properties", info}]
    assert artifact.(boot)["purl"] == "pkg:maven/org.example/orders@2.0.1"
    assert artifact.([{"META-INF/build-info.properties", info}])["group"] == "org.example"

    assert artifact.([pom("org.example", "orders-app", "2.0.1") | boot])["artifact"] ==
             "orders-app"

    refute Map.has_key?(
             artifact.([{"META-INF/build-info.properties", "build.group=org.example\n"}]),
             "group"
           )
  end

  test "reads plain JARs" do
    jar = fixture()
    {:ok, entries, _} = SdmapJavaArchive.Zip.entries(jar)
    lib = Enum.find(entries, &(&1.name == "BOOT-INF/lib/greeting-lib-1.0.0.jar"))
    {:ok, lib_bytes} = SdmapJavaArchive.Zip.read(jar, lib)

    {:ok, c} = Analyzer.analyze(input(lib_bytes))
    types = c.elements |> Enum.map(&{&1.type, &1.key}) |> Enum.sort()

    assert types == [
             {"artifact", "artifact"},
             {"function", "io.sdmap.greeting.Greeter#<init>()V"},
             {"function",
              "io.sdmap.greeting.Greeter#greet(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"},
             {"namespace", "io.sdmap.greeting"},
             {"operation",
              "java io.sdmap:greeting-lib io.sdmap.greeting.Greeter#greet(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;"},
             {"unit", "io.sdmap.greeting.Greeter"}
           ]

    assert Enum.find(c.elements, &(&1.type == "artifact")).attributes["purl"] ==
             "pkg:maven/io.sdmap/greeting-lib@1.0.0"
  end

  describe "lambdas" do
    @lambdas "io.sdmap.handed.Lambdas#"
    @work @lambdas <> "work()V"

    # The nodes of a method of Lambdas, and for each of its lambdas whether it
    # is only possible, by its node and by its link, or `:never` without a link.
    defp lambdas_of(name, class \\ @lambdas) do
      {:ok, c} = Analyzer.analyze(input(File.read!(@handed)))
      from = Enum.find(c.elements, &String.starts_with?(&1.key, class <> name <> "("))
      nodes = from.attributes["control_flow"]["nodes"]
      made = for %{"lambda" => true} = node <- nodes, do: node

      links =
        for {key, to, a} <- calls_by_key(c), key == from.key, into: %{}, do: {to, a["handed"]}

      {nodes,
       for n <- made do
         case Map.fetch(links, n["method"]) do
           {:ok, handed} ->
             assert handed == n["kept"]
             handed == true

           :error ->
             if n["kept"], do: :never, else: false
         end
       end}
    end

    test "a call on a lambda names its code, with what it captured" do
      {nodes, [false]} = lambdas_of("calledLater")
      assert [%{"lambda" => true}, _other, run] = for(%{"kind" => "call"} = n <- nodes, do: n)
      assert %{"method" => @work, "dispatch" => true} = run
      refute run["lambda"]

      {nodes, [false]} = lambdas_of("capturing")
      [made, run] = for %{"kind" => "call"} = n <- nodes, do: n
      assert run["method"] == made["method"]
      assert run["from"] == [%{"parameter" => 0}, %{"constant" => "\"a\""}]

      {nodes, [false, false]} = lambdas_of("either")
      made = for %{"lambda" => true, "method" => key} <- nodes, do: key
      assert [^made] = for(%{"handed" => keys} <- nodes, do: keys)
    end

    test "a lambda that the method only keeps is only possible" do
      # Another method runs the steps.
      assert {_nodes, [true, :never]} = lambdas_of("stored")
      assert {_nodes, [true]} = lambdas_of("keptInBox")
      # Code that is not here may have the list, or be what runs.
      assert {_nodes, [true]} = lambdas_of("addedToShared")
      assert {_nodes, [true]} = lambdas_of("addedForSubclass")
      assert {_nodes, [true]} = lambdas_of("foldedByAny")
    end

    test "a lambda that nothing can run has no link" do
      assert {_nodes, [false, :never]} = lambdas_of("folded")
      assert {_nodes, [:never]} = lambdas_of("neverRun")
      assert {_nodes, [:never]} = lambdas_of("lazyAndNeverRead")
      assert {_nodes, [:never]} = lambdas_of("addedAndNeverRead")
    end

    test "a lambda counts as run where the method goes on with it, or in doubt" do
      assert {_nodes, [false, false]} = lambdas_of("storedAndRun")
      assert {_nodes, [false]} = lambdas_of("boxed")
      assert {_nodes, [false, false]} = lambdas_of("inArray")
    end

    test "a lambda of a stream runs at the call that ends the stream" do
      {nodes, [false, false]} = lambdas_of("lazy")

      at = fn name ->
        Enum.find_index(nodes, &(is_binary(&1["method"]) and &1["method"] =~ "#" <> name <> "("))
      end

      assert [runs, nil] = for(%{"lambda" => true} = n <- nodes, do: n["runs"])
      assert runs == at.("forEach")
      assert at.("map") < at.("other")
    end
  end

  describe "code that runs in parallel" do
    # The nodes of a method of Beside that start code beside it or wait for
    # it, by the names of the methods they call, with what they wait for.
    defp beside(name) do
      {:ok, c} = Analyzer.analyze(input(File.read!(@handed)))

      from =
        Enum.find(c.elements, &String.starts_with?(&1.key, "io.sdmap.handed.Beside##{name}("))

      nodes = from.attributes["control_flow"]["nodes"]

      called = fn i ->
        nodes |> Enum.at(i) |> Map.get("method") |> then(&hd(Regex.run(~r/[^#.$]+(?=[(])/, &1)))
      end

      for {node, i} <- Enum.with_index(nodes), node["parallel"] || node["waits_for"] do
        starts = if node["parallel"], do: [:starts], else: []
        {called.(i), starts ++ Enum.map(node["waits_for"] || [], called)}
      end
    end

    test "names what a method starts beside itself and where it waits" do
      assert beside("forgets") == [{"execute", [:starts]}]
      assert beside("waits") == [{"submit", [:starts]}, {"get", ["submit"]}]
      assert beside("thread") == [{"start", [:starts]}, {"join", ["start"]}]
      assert beside("own") == [{"start", [:starts]}, {"join", ["start"]}]
      assert beside("task") == [{"start", [:starts]}, {"get", ["start"]}]
      assert beside("tasks") == [{"invokeAll", [:starts, "invokeAll"]}]
      assert beside("loop") == [{"submit", [:starts]}, {"get", ["submit"]}]
      assert beside("several") == [{"forEach", [:starts, "forEach"]}]
      assert beside("latch") == [{"execute", [:starts]}, {"await", ["execute"]}]
      assert beside("closes") == [{"submit", [:starts]}, {"awaitTermination", ["submit"]}]
    end

    test "follows futures through callbacks, streams and other methods" do
      assert beside("chain") == [
               {"supplyAsync", [:starts]},
               {"thenAccept", [:starts, "supplyAsync"]},
               {"join", ["thenAccept"]}
             ]

      assert beside("both") == [
               {"runAsync", [:starts]},
               {"supplyAsync", [:starts]},
               {"join", ["runAsync", "supplyAsync"]}
             ]

      # The function that `map` runs starts them.
      assert beside("streams") == [{"map", ["map"]}]
      assert beside("helper") == [{"join", ["load"]}]
    end

    test "an executor that runs its tasks in the calling thread starts nothing" do
      assert beside("inPlace") == []
    end
  end

  describe "lambdas that an object of the JDK runs later" do
    @later "io.sdmap.handed.Later#"

    # For each lambda whether it is only possible, or `:never`.
    defp later(name), do: name |> lambdas_of(@later) |> elem(1)

    test "a thread, a task or a queue runs its code only if the code goes on with it" do
      assert later("started") == [:never, false]
      assert later("ran") == [false]
      assert later("cancelledTask") == [:never]
      assert later("queued") == [:never, false]
      # Other code gets the thread.
      assert later("returned") == [false]
      assert later("listed") == [false]
      assert [false | _] = later("handedOn")
    end

    test "a callback of a future that never has a result does not run" do
      assert later("open") == [:never, :never]
      assert later("openFromMethod") == [:never]
      assert later("failed") == [:never, true]
      assert later("completed") == [false]
      assert later("completedElsewhere") == [false]
    end

    test "what runs only after a failure is only possible" do
      assert later("recovered") == [false, true]
      assert later("rejected") == [true, false]
    end

    test "an executor of the source that drops its tasks runs none" do
      assert [:never, :never, :never | _] = later("dropped")
    end

    test "a barrier in a field and a task in a parameter run what they hold" do
      c = handed_app()
      assert {@later <> "work()V", %{"handed" => true}} = find_call(c, "awaited()V", "work()V")
      assert {_, %{"handed" => true}} = find_call(c, "forked()V", "compute()V")
    end

    defp find_call(c, from, to),
      do:
        Enum.find(calls_of(c, @later <> from), fn {key, _} ->
          String.ends_with?(key, "#" <> to)
        end)
  end

  describe "objects handed to code outside the source" do
    @jobs "io.sdmap.handed.Jobs#"
    @task_run "io.sdmap.handed.Task#run()V"
    @execute "java.util.concurrent.Executor#execute(Ljava/lang/Runnable;)V"

    defp handed_app do
      {:ok, c} = Analyzer.analyze(input(File.read!(@handed)))
      c
    end

    # The calls of a method as {to, attributes}, in their order.
    defp calls_of(contribution, from) do
      for({^from, to, a} <- calls_by_key(contribution), do: {to, a})
      |> Enum.sort_by(fn {_to, a} -> a["order"] end)
    end

    defp node_of(contribution, key, method) do
      %Element{attributes: a} = Enum.find(contribution.elements, &(&1.key == key))
      Enum.find(a["control_flow"]["nodes"], &(&1["method"] == method))
    end

    test "the method calls what the code may call back, where it hands the object over" do
      c = handed_app()

      assert calls_of(c, @jobs <> "named()V") == [
               {"io.sdmap.handed.Store#open()V", %{"order" => 0}},
               {"io.sdmap.handed.Task#<init>(Lio/sdmap/handed/Store;)V", %{"order" => 1}},
               {@task_run, %{"order" => 2}},
               # Not Task.submit, which Runnable does not declare.
               {"io.sdmap.handed.Store#close()V", %{"order" => 3}}
             ]

      assert node_of(c, @jobs <> "named()V", @execute)["handed"] == [@task_run]

      assert {"io.sdmap.handed.Jobs$1#run()V", %{"order" => 1}} in calls_of(
               c,
               @jobs <> "anonymous()V"
             )

      # Thread.start() runs on the object: it calls the run() of Worker.
      assert {"io.sdmap.handed.Worker#run()V", %{"order" => 1}} in calls_of(
               c,
               @jobs <> "started()V"
             )
    end

    test "this handed over may be an object of a class below" do
      assert calls_of(
               handed_app(),
               "io.sdmap.handed.Task#submit(Ljava/util/concurrent/Executor;)V"
             ) ==
               [{@task_run, %{"order" => 0, "handed" => true, "dispatch" => true}}]
    end

    test "a setter, a parameter of type Object and a plain getter hand nothing over" do
      c = handed_app()
      handed = for {from, to, %{"handed" => true}} <- calls_by_key(c), do: {from, to}

      refute Enum.any?(handed, fn {from, _to} ->
               from in [
                 @jobs <> "configured()Ljava/lang/Thread;",
                 @jobs <> "kept(Ljava/util/List;)V"
               ]
             end)

      refute Enum.any?(handed, fn {_from, to} -> to =~ "getStore" end)
    end

    test "a call through a library type on an object made there calls the method of its class" do
      c = handed_app()
      get = "io.sdmap.handed.Loader#get()Ljava/lang/Object;"

      assert calls_of(c, @jobs <> "direct()Ljava/lang/String;") == [
               {"io.sdmap.handed.Loader#<init>(Lio/sdmap/handed/Store;)V", %{"order" => 0}},
               {get, %{"order" => 1}}
             ]

      assert %{"on" => %{"node" => _}} = node_of(c, @jobs <> "direct()Ljava/lang/String;", get)
    end

    test "a call on a field calls the lambda that the code keeps there" do
      c = handed_app()
      registry = "io.sdmap.handed.Registry#"
      first = {registry <> "first(Ljava/lang/String;)V", %{"order" => 0}}
      text = {registry <> "text()Ljava/lang/String;", %{"order" => 0}}

      # Put into the map in the field, written to the field, and stored by
      # the constructor for its caller.
      assert calls_of(c, registry <> "named(Ljava/lang/String;)V") == [first]
      assert calls_of(c, registry <> "direct(Ljava/lang/String;)V") == [first]
      assert calls_of(c, registry <> "passed()Ljava/lang/String;") == [text]

      node = node_of(c, registry <> "named(Ljava/lang/String;)V", elem(first, 0))
      assert %{"on" => %{"node" => _}} = node
      refute Map.has_key?(node, "standard_library")
    end

    test "each of several lambdas that a field keeps may be the one called" do
      c = handed_app()
      all = "io.sdmap.handed.Registry#all()V"
      step = "io.sdmap.handed.Registry#lambda$create$0(Lio/sdmap/handed/Store;)V"
      second = "io.sdmap.handed.Registry#second()V"

      assert calls_of(c, all) == [
               {step, %{"order" => 0, "handed" => true}},
               {second, %{"order" => 1, "handed" => true}}
             ]

      assert node_of(c, all, "java.lang.Runnable#run()V")["handed"] == [step, second]
    end

    test "a call reaches the objects and lambdas that the code keeps behind types of the JDK" do
      c = handed_app()
      plans = "io.sdmap.handed.Plans#"
      batch = "io.sdmap.handed.Plans$Batch#run()V"
      steps = ["io.sdmap.handed.Plans$Step#lambda$static$0(Lio/sdmap/handed/Store;)V"]
      steps = ["io.sdmap.handed.Store#open()V" | steps]

      # Only what a call gains: neither constructors nor lambdas it makes.
      reached = fn method ->
        for {to, a} <- calls_of(c, plans <> method),
            not (to =~ "<init>" or to =~ "Plans#"),
            do: {to, a["handed"] == true}
      end

      assert reached.("field()Ljava/lang/String;") ==
               [{"io.sdmap.handed.Loader#get()Ljava/lang/Object;", false}]

      assert reached.("map()V") == [{@task_run, false}]
      assert reached.("each()V") == [{batch, true}]
      assert reached.("eachByLambda()V") == [{batch, true}]
      # The list is asked, not what is in it.
      assert reached.("none()Z") == []

      # A constant of an enum, by its field and by a getter.
      assert Enum.sort(reached.("constant()V")) == Enum.sort(for s <- steps, do: {s, true})
      getter = {"io.sdmap.handed.Plans$Step#action()Ljava/util/function/Consumer;", false}

      assert Enum.sort(reached.("getter()V")) ==
               Enum.sort([getter | for(s <- steps, do: {s, true})])

      # What a method returns, and what one that is given an object calls.
      assert reached.("returned()V") == [{@task_run, false}]
      assert reached.("passed()V") == [{@task_run, true}]

      # What a static field keeps, put there by an initializer or a method.
      assert reached.("staticMap()V") == [{@task_run, false}]

      assert [{"io.sdmap.handed.Loader#get()Ljava/lang/Object;", false}] =
               reached.("staticGetter()Ljava/lang/String;")

      assert {plans <> "lambda$static$0()V", %{"order" => 0}} in calls_of(
               c,
               plans <> "staticLambda()V"
             )

      # The map has the nodes of a control flow only.
      refute Enum.any?(
               c.elements,
               &is_map_key(&1.attributes["control_flow"] || %{}, "static_writes")
             )
    end

    test "a call may run the code that an object of the JDK in a field holds" do
      c = handed_app()
      holders = "io.sdmap.handed.Holders"

      reached = fn method ->
        for {to, %{"handed" => true}} <- calls_of(c, holders <> "#" <> method),
            do: to |> String.replace_prefix(holders, "") |> String.replace(~r/\(.*/, "")
      end

      # Given to a constructor, to a static method, to a call that registers it.
      assert reached.("start()V") == ["#work"]
      assert reached.("initial()Ljava/lang/String;") == ["#lambda$static$0"]
      assert reached.("fire()V") == ["$Audit#propertyChange"]
      assert Enum.sort(reached.("chained()V")) == ["#first", "#second"]

      # What the class of the object overrides, not its other methods.
      assert reached.("overridden()Ljava/lang/String;") == ["$Session#initialValue"]

      # A call that gets what a field or a collection keeps.
      assert reached.("sort(Ljava/util/List;)V") == ["#lambda$static$1"]
      pool = "(Ljava/util/concurrent/ExecutorService;)V"
      for m <- ~w(added mapped), do: assert(reached.(m <> pool) == ["$Job#call"])

      # Through a list in a map, and an array: one that is surely called.
      for m <- ~w(nested indexed), do: assert(work?(c, holders, m))

      assert reached.("idle()Z") == []
    end

    test "a method of the JDK runs what a class overrides for it" do
      c = handed_app()
      hooks = "io.sdmap.handed.Hooks"

      reached = fn method ->
        for {to, a} <- calls_of(c, hooks <> "#" <> method),
            to = to |> String.replace_prefix(hooks, "") |> String.replace(~r/\(.*/, ""),
            to =~ ~r/#(run|call|done|setException|beforeExecute|terminated|try\w+)$/,
            do: {to, a["handed"] == true}
      end

      assert reached.("execute()V") == [{"$Pool#beforeExecute", false}]
      assert reached.("shutdown()V") == [{"$Pool#terminated", true}]
      assert reached.("acquire()V") == [{"$Latch#tryAcquire", false}]

      assert reached.("result()V") == [
               {"$Result#done", false},
               {"$Result#setException", true},
               {"$Result#run", false}
             ]

      assert reached.("cancel()V") == []

      # Surely run where the one object is known and the call runs it.
      pool = "Ljava/util/concurrent/ExecutorService;"
      assert reached.("started()V") == [{"$Tick#run", false}]
      assert reached.("idle()V") == [{"$Tick#run", true}]
      assert reached.("one(#{pool}ZLjava/lang/Runnable;)V") == [{"$Tick#run", true}]
      assert reached.("all(#{pool})V") == [{"$Job#call", false}]
    end

    test "a call by reflection runs what the code names" do
      c = handed_app()
      named = "io.sdmap.handed.Named"

      reached = fn method ->
        for {to, a} <- calls_of(c, named <> "#" <> method),
            to = to |> String.replace_prefix(named, "") |> String.replace(~r/\(.*/, ""),
            not (to =~ "<init>"),
            do: {to, a["handed"] == true}
      end

      assert reached.("method()V") == [{"$PortA#go", false}]
      assert reached.("handle()V") == [{"$PortA#go", false}]
      assert reached.("annotated()V") == [{"$PortB#go", true}]
      # The operation of the interface, not its getter or another method.
      assert reached.("managed()V") == [{"$Cache#clear", true}]
      # The handler instead of the classes that implement the interface.
      assert reached.("proxied()V") == [{"$Handler#invoke", false}]
      assert reached.("unknown(Ljava/lang/String;)V") == []

      # Making the proxy runs nothing.
      refute node_of(
               c,
               named <> "#proxy()Lio/sdmap/handed/Named$Port;",
               "java.lang.reflect.Proxy#newProxyInstance(Ljava/lang/ClassLoader;[Ljava/lang/Class;" <>
                 "Ljava/lang/reflect/InvocationHandler;)Ljava/lang/Object;"
             )["indirect"]

      invoke =
        "java.lang.reflect.Method#invoke(Ljava/lang/Object;[Ljava/lang/Object;)" <>
          "Ljava/lang/Object;"

      assert %{"indirect" => true} = node_of(c, named <> "#unknown(Ljava/lang/String;)V", invoke)

      # An object made by the name of its class, or that a caller passes.
      init = named <> "$PortA#<init>()V"
      make = named <> "#make(Ljava/lang/Class;)Lio/sdmap/handed/Named$Port;"

      for method <- [named <> "#created()V", make] do
        node = node_of(c, method, init)
        assert {node["kind"], node["class"]} == {"create", named <> "$PortA"}
      end

      assert %{"objects" => [%{"class" => named <> "$PortB"}]} ==
               c
               |> node_of(named <> "#service()V", "java.util.Iterator#next()Ljava/lang/Object;")
               |> Map.take(["objects"])
    end

    test "what Java runs by itself is linked where it has an effect" do
      c = handed_app()
      implied = "io.sdmap.handed.Implied"

      # What a method reaches, without what it calls itself.
      runs = fn method ->
        for {to, %{"handed" => true} = a} <- calls_of(c, implied <> "#" <> method),
            do:
              {to |> String.replace_prefix(implied <> "$", "") |> String.replace(~r/\(.*/, ""),
               a["dispatch"] == true}
      end

      order = "(Lio/sdmap/handed/Implied$Order;)"
      text = "Ljava/lang/String;"

      # A class below `Order` may override the method, unless the object
      # is made in sight.
      assert runs.("joined" <> order <> text) == [{"Order#toString", true}]
      assert runs.("printed(Ljava/io/PrintStream;)V") == [{"Order#toString", true}]

      assert runs.("known(Ljava/util/Set;Lio/sdmap/handed/Implied$Order;)Z") ==
               [{"Order#hashCode", true}, {"Order#equals", true}]

      assert runs.("listed" <> order <> "Z") == [{"Order#equals", true}]
      assert runs.("sorted()V") == [{"Order#compareTo", true}]
      assert runs.("tree(Ljava/util/Map;)V") == [{"Order#compareTo", false}]

      assert runs.("write(Ljava/io/ObjectOutputStream;)V") == [{"Order#writeObject", false}]

      assert runs.("read(Ljava/io/ObjectInputStream;)Lio/sdmap/handed/Implied$Order;") ==
               [{"Order#readObject", false}]

      # Only the exception that arrives at the handler.
      assert runs.("failed(Z)" <> text) == [{"Failed#getMessage", false}]

      # A value in a map is not compared.
      assert runs.("valued" <> order <> "V") == []

      # A `toString` without an effect and a constant tell nothing.
      assert runs.("plain(Lio/sdmap/handed/Implied$Item;)" <> text) == []
      assert runs.("constant()I") == []

      # The first use of a class runs its static code, and that of the
      # class above it; the class itself is in use already.
      static = [{"Settings#<clinit>", false}, {"Base#<clinit>", false}]
      assert runs.("uses()V") == static
      assert runs.("reads()" <> text) == static

      assert calls_of(c, implied <> "$Settings#twice()V") == [
               {implied <> "$Settings#touch()V", %{"order" => 0}}
             ]

      # The node that uses the class first names it.
      assert node_of(c, implied <> "#uses()V", implied <> "$Settings#touch()V")["handed"] ==
               [implied <> "$Settings#<clinit>()V", implied <> "$Base#<clinit>()V"]

      refute node_of(c, implied <> "#uses()V", implied <> "$Settings#<init>()V")["handed"]
    end

    defp work?(c, class, method),
      do: Enum.any?(calls_of(c, "#{class}##{method}()V"), &(elem(&1, 0) == class <> "#work()V"))

    test "a call that another source of the map resolves hands nothing over" do
      function = fn source, key, nodes ->
        Element.new("function", source, key,
          attributes:
            if(nodes, do: %{"control_flow" => %{"nodes" => nodes, "edges" => []}}, else: %{})
        )
      end

      class = fn name, kind, interfaces, methods ->
        methods = for {m, access} <- methods, do: %{name: m, descriptor: "()V", access: access}

        %{
          name: name,
          kind: kind,
          access: [],
          super: "java.lang.Object",
          interfaces: interfaces,
          methods: methods
        }
      end

      create = %{"kind" => "create", "class" => "a.Task"}

      over = fn method ->
        %{"kind" => "call", "method" => method, "handed" => ["a.Task#run()V"]}
      end

      idle = %{"kind" => "call", "method" => "b.Runner#idle()V"}

      go = function.("a", "a.Caller#go()V", [create, over.("b.Runner#take()V")])
      keep = function.("a", "a.Caller#keep()V", [create, over.("x.Lib#take()V"), idle])
      run = function.("a", "a.Task#run()V", nil)
      take = function.("b", "b.Runner#take()V", nil)
      rest = function.("b", "b.Runner#idle()V", nil)

      sources = [
        %{
          id: "a",
          classes: [
            class.("a.Caller", "class", [], [{"go", ["public"]}, {"keep", ["public"]}]),
            class.("a.Task", "class", ["java.lang.Runnable"], [{"run", ["public"]}])
          ],
          open: %{
            "a.Caller#go()V" => [{{"b.Runner", "take", "()V"}, false, 0}],
            "a.Caller#keep()V" => [{{"b.Runner", "idle", "()V"}, false, 1}]
          }
        },
        %{
          id: "b",
          classes: [
            class.("b.Runner", "class", [], [
              {"take", ["public", "static"]},
              {"idle", ["public", "static"]}
            ])
          ],
          open: %{}
        }
      ]

      links = [
        Link.new("calls", go.id, run.id, %{"order" => 0, "handed" => true}),
        Link.new("calls", keep.id, run.id, %{"order" => 0, "handed" => true})
      ]

      {elements, links} = SdmapJar.Across.join([go, keep, run, take, rest], links, sources)
      calls = for l <- links, do: {l.from, l.to, l.attributes}

      assert Enum.sort(calls) ==
               Enum.sort([
                 {go.id, take.id, %{"order" => 0}},
                 {keep.id, run.id, %{"order" => 0, "handed" => true}},
                 {keep.id, rest.id, %{"order" => 1}}
               ])

      nodes = fn id -> Enum.find(elements, &(&1.id == id)).attributes["control_flow"]["nodes"] end
      refute Enum.any?(nodes.(go.id), &Map.has_key?(&1, "handed"))
      assert Enum.any?(nodes.(keep.id), &Map.has_key?(&1, "handed"))
    end
  end

  defp pom(group, artifact, version) do
    {"META-INF/maven/#{group}/#{artifact}/pom.properties",
     "groupId=#{group}\nartifactId=#{artifact}\nversion=#{version}\n"}
  end

  test "reads the modules and shared libraries of an EAR, not its classes" do
    web = zip([pom("org.example", "orders-web", "1.0"), {"WEB-INF/web.xml", "<web-app/>"}])
    ejb = zip([{"org/example/Orders.class", "not read"}])
    shared = zip([pom("org.example", "shared", "2.0")])

    ear =
      zip([
        {"META-INF/application.xml", "<application/>"},
        {"orders-web-1.0.war", web},
        {"orders-ejb.jar", ejb},
        {"lib/shared-2.0.jar", shared},
        {"lib/nested/ignored.jar", shared},
        {"org/example/Stray.class", "not read"}
      ])

    {:ok, c} = Analyzer.analyze(input(ear))

    artifact = Enum.find(c.elements, &(&1.type == "artifact"))
    assert artifact.attributes["layout"] == "ear"

    libraries =
      for e <- c.elements, e.type == "library", do: {e.key, e.name, e.attributes["path"]}

    assert Enum.sort(libraries) == [
             {"path:orders-ejb.jar", "orders-ejb.jar", "orders-ejb.jar"},
             {"pkg:maven/org.example/orders-web@1.0", "orders-web 1.0", "orders-web-1.0.war"},
             {"pkg:maven/org.example/shared@2.0", "shared 2.0", "lib/shared-2.0.jar"}
           ]

    assert Enum.map(c.elements, & &1.type) -- ["artifact", "library", "library", "library"] == []
    assert c.diagnostics == []
  end

  test "an archive with a WAR at its top level and without application.xml is an EAR" do
    ear = zip([{"app.war", zip([{"WEB-INF/web.xml", "<web-app/>"}])}])
    {:ok, c} = Analyzer.analyze(input(ear))
    assert Enum.find(c.elements, &(&1.type == "artifact")).attributes["layout"] == "ear"
    assert [%{key: "path:app.war"}] = Enum.filter(c.elements, &(&1.type == "library"))
  end

  test "validates options" do
    assert Analyzer.validate_options(%{"max_entries" => 10}) == :ok

    assert {:error, [{"/max_ratio", _}, {"/x", _}]} =
             Analyzer.validate_options(%{"max_ratio" => 0, "x" => 1})

    assert Analyzer.validate_options(%{"control_flow" => false}) == :ok
    assert {:error, [{"/control_flow", _}]} = Analyzer.validate_options(%{"control_flow" => "no"})
  end

  test "gives each method with code its control flow, unless switched off" do
    method = fn c, key -> Enum.find(c.elements, &(&1.type == "function" and &1.key == key)) end
    key = "io.sdmap.sample.owner.OwnerService#welcome(J)Ljava/lang/String;"

    {:ok, on} = Analyzer.analyze(input(fixture()))
    flow = method.(on, key).attributes["control_flow"]
    assert [%{"kind" => "initial"} | _] = flow["nodes"]
    assert List.last(flow["nodes"]) == %{"kind" => "final"}

    {:ok, off} = Analyzer.analyze(input(fixture(), %{"control_flow" => false}))
    refute Map.has_key?(method.(off, key).attributes, "control_flow")
  end

  property "the result does not depend on the order of entries in the JAR" do
    jar = fixture()
    {:ok, entries, _} = SdmapJavaArchive.Zip.entries(jar)
    files = for e <- entries, do: {e.name, elem(SdmapJavaArchive.Zip.read(jar, e), 1)}
    {:ok, expected} = Analyzer.analyze(input(zip(files)))
    expected = canonical(%{expected | elements: Enum.map(expected.elements, &strip_digests/1)})

    check all(seed <- integer(), max_runs: 10) do
      shuffled = Enum.sort_by(files, &:erlang.phash2({&1, seed}))
      {:ok, c} = Analyzer.analyze(input(zip(shuffled)))
      assert canonical(%{c | elements: Enum.map(c.elements, &strip_digests/1)}) == expected
    end
  end

  # The digest and size of the artifact change with the entry order; all
  # else must not.
  defp strip_digests(%Element{type: "artifact"} = e),
    do: %{e | attributes: Map.drop(e.attributes, ["sha256", "size"])}

  defp strip_digests(e), do: e
end
