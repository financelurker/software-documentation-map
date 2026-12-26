# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: Apache-2.0

defmodule SdmapSpec.ContractTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias SdmapSpec.Contract

  doctest Contract

  @examples Path.expand("../examples", __DIR__)

  defp example, do: @examples |> Path.join("map.json") |> File.read!() |> JSON.decode!()

  test "the contract id is the documented digest" do
    assert Contract.id("call", "http", nil, "GET /owners/{}") ==
             SdmapSpec.Id.digest(~s(["call","http",null,"GET /owners/{}"]))

    refute Contract.id("call", "http", nil, "GET /a") ==
             Contract.id("call", "http", "svc", "GET /a")
  end

  test "every concept and every realization link has a category" do
    concepts = Contract.realization_links() |> Map.values() |> Enum.map(&elem(&1, 0))

    for concept <- Enum.uniq(concepts ++ Map.values(Contract.concepts())) do
      assert Contract.category(concept) in ["data", "control", "configuration", "human"]
    end

    assert Contract.category("data") == "data"
    assert Contract.category("call") == "control"
    assert Contract.category("trigger") == "control"
    assert Contract.category("configuration") == "configuration"
    assert Contract.category("interaction") == "human"
  end

  test "an interaction is a contract that the application offers and a human uses" do
    assert Contract.concept("interaction") == "interaction"
    assert Contract.realization_links()["offers"] == {"interaction", :in}
    assert Contract.realization_links()["uses"] == {"interaction", :out}
    assert Contract.returns?("interaction")

    assert Contract.key("web", "petclinic", "POST /owners/{}/edit") ==
             "web petclinic POST /owners/{}/edit"
  end

  test "gRPC namespaces name the host of a channel target" do
    for {target, namespace} <- [
          {"dns:///orders.shop.svc:443", "orders.shop.svc"},
          {"dns://8.8.8.8/Orders:443", "orders"},
          {"dns:orders", "orders"},
          {"static://inventory:9090", "inventory"},
          {"static://user:pw@inventory:9090", "inventory"},
          {"discovery:///billing", "billing"},
          {"xds:///Billing.Prod", "billing.prod"},
          {"ipv4:10.0.0.2:50051,10.0.0.1", "10.0.0.1,10.0.0.2"},
          {"ipv6:[::1]:50051", "::1"},
          {"[2001:db8::1]:443", "2001:db8::1"},
          {"Localhost:50051", "localhost"},
          {"orders", "orders"},
          {"orders?lb=round_robin", "orders"},
          {"unix:/tmp/grpc.sock", nil},
          {"unix:///tmp/grpc.sock", nil},
          {"in-process:test", nil},
          {"${orders.target}", nil},
          {"static://${orders.host}:9090", nil},
          {"", nil},
          {"   ", nil}
        ] do
      assert Contract.grpc_namespace(target) == namespace, inspect(target)
    end
  end

  property "a gRPC namespace does not depend on case, port or user info" do
    host = StreamData.string([?a..?z, ?0..?9, ?.], min_length: 1, max_length: 20)

    check all(
            h <- host,
            port <- StreamData.integer(1..65_535),
            scheme <- StreamData.member_of(["dns:///", "static://", "", "xds:///"]),
            user <- StreamData.member_of(["", "user@", "user:secret@"])
          ) do
      target = scheme <> user <> String.upcase(h) <> ":#{port}"
      assert Contract.grpc_namespace(target) == h, inspect(target)
    end
  end

  test "canonical HTTP paths" do
    for {path, canonical} <- [
          {"", "/"},
          {"/", "/"},
          {"owners", "/owners"},
          {"//owners///{id}/", "/owners/{}"},
          {"/owners/{ownerId:\\d+}", "/owners/{}"},
          {"/codes/{code:[a-z]{3}}/x", "/codes/{}/x"},
          {"/owners/:id/pets/:petId", "/owners/{}/pets/{}"},
          {"/files/{name}.{ext}", "/files/{}.{}"},
          {"${api.prefix}/owners/{id}", "/${api.prefix}/owners/{}"},
          {"/owners?page=1", "/owners"},
          {"/owners#top", "/owners"},
          {"/static/**", "/static/**"}
        ] do
      assert Contract.http_path(path) == canonical, inspect(path)
    end

    assert Contract.http_address("patch", "/a") == "PATCH /a"
  end

  property "spellings of one path have one address and one contract id" do
    check all(
            segments <-
              list_of(
                one_of([
                  string(:alphanumeric, min_length: 1),
                  map(string(:alphanumeric, min_length: 1), &{:var, &1})
                ]),
                max_length: 6
              ),
            style <- member_of([:spring, :pattern, :colon]),
            trailing <- boolean(),
            doubled <- boolean()
          ) do
      spell = fn
        {:var, name}, :spring -> "{" <> name <> "}"
        {:var, name}, :pattern -> "{" <> name <> ":[0-9]{1,3}}"
        {:var, name}, :colon -> ":" <> name
        literal, _ -> literal
      end

      sep = if doubled, do: "//", else: "/"

      path =
        sep <> Enum.map_join(segments, sep, &spell.(&1, style)) <> if(trailing, do: "/", else: "")

      plain = "/" <> Enum.map_join(segments, "/", &spell.(&1, :spring))

      assert Contract.http_address("get", path) == Contract.http_address("GET", plain)
    end
  end

  test "keys and namespaces" do
    assert Contract.key("http", "inventory", "GET /stock/{}") == "http inventory GET /stock/{}"
    assert Contract.namespace("-") == nil
    assert Contract.namespace("") == nil
    assert Contract.namespace("inventory") == "inventory"
  end

  test "concepts, roles and returns" do
    assert Contract.concept("operation") == "call"
    assert Contract.concept("unit") == nil
    assert Contract.realization_links()["publishes"] == {"message", :out}
    assert Contract.concept("config_source") == "configuration"
    assert Contract.realization_links()["requires"] == {"configuration", :out}
    assert Contract.realization_links()["provides"] == {"configuration", :in}
    assert Contract.returns?("call")
    refute Contract.returns?("message")
    refute Contract.returns?("configuration")
  end

  describe "map rules" do
    test "the example's operation is valid" do
      assert [%{"type" => "operation"}] =
               Enum.filter(example()["elements"], &(&1["type"] == "operation"))

      assert SdmapSpec.validate(:map, example()) == :ok
    end

    test "report a contract without contract attribute" do
      map = example()
      i = Enum.find_index(map["elements"], &(&1["type"] == "operation"))
      map = update_in(map, ["elements", Access.at(i), "attributes"], &Map.delete(&1, "contract"))

      assert {:error, [{"/elements/#{i}/attributes", "is missing the member contract"}]} ==
               SdmapSpec.validate(:map, map)
    end

    test "resolved_from names the part, key, file and profile of each value used" do
      map = example()
      i = Enum.find_index(map["elements"], &(&1["type"] == "operation"))
      at = ["elements", Access.at(i), "attributes", "resolved_from"]

      source = %{
        "part" => "namespace",
        "key" => "spring.application.name",
        "file" => "BOOT-INF/classes/application.yml",
        "profile" => "default"
      }

      assert SdmapSpec.validate(:map, put_in(map, at, [source])) == :ok

      assert {:error, [{_, _}]} =
               SdmapSpec.validate(:map, put_in(map, at, [%{source | "part" => "value"}]))

      assert {:error, [{_, _}]} =
               SdmapSpec.validate(:map, put_in(map, at, [Map.put(source, "value", "petclinic")]))
    end

    test "report a wrong contract id, concept or namespace" do
      map = example()
      i = Enum.find_index(map["elements"], &(&1["type"] == "operation"))
      at = ["elements", Access.at(i), "attributes", "contract"]
      path = "/elements/#{i}/attributes/contract"

      wrong_id = put_in(map, at ++ ["address"], "GET /other")

      assert {:error, [{^path, "id must be the contract id"}]} =
               SdmapSpec.validate(:map, wrong_id)

      wrong_concept = put_in(map, at ++ ["concept"], "message")

      assert {:error, [{^path, "concept must be call for this element type"}]} =
               SdmapSpec.validate(:map, wrong_concept)

      dash = put_in(map, at ++ ["namespace"], "-")

      assert {:error, [{^path, "namespace must be null when it is unknown, not -"}]} =
               SdmapSpec.validate(:map, dash)
    end

    test "report realization links of the wrong concept or direction" do
      map = example()
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))

      listens = put_in(map, ["links", Access.at(j), "type"], "listens")

      assert SdmapSpec.validate(:map, listens) ==
               {:error, [{"/links/#{j}", "must lead to a contract of the concept message"}]}

      %{"from" => from, "to" => to} = Enum.at(map["links"], j)
      reversed = %{"type" => "exposes", "from" => to, "to" => from, "attributes" => %{}}

      links =
        Enum.sort_by([reversed | map["links"]], &{&1["from"], &1["type"], &1["to"]})

      k = Enum.find_index(links, &(&1 == reversed))

      assert {:error, errors} = SdmapSpec.validate(:map, %{map | "links" => links})
      assert {"/links/#{k}", "must lead from an element that is not a contract"} in errors
    end

    test "report a binds link that does not lead from a config_property to a config_source" do
      map = example()
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))
      binds = put_in(map, ["links", Access.at(j), "type"], "binds")

      assert {:error, errors} = SdmapSpec.validate(:map, binds)

      assert Enum.any?(errors, fn {_, message} ->
               message == "must lead from a config_property to a config_source"
             end)
    end

    # The example with a message type that its operation carries and two
    # components, one intercepting the other; elements and links sorted.
    defp resort(map),
      do:
        Map.update!(map, "links", &Enum.sort_by(&1, fn l -> {l["from"], l["type"], l["to"]} end))

    defp with_grpc_parts(map) do
      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))
      operation = Enum.find(map["elements"], &(&1["type"] == "operation"))

      element = fn type, key, attributes ->
        %{
          "id" => SdmapSpec.Id.element_id(type, artifact["source"], key),
          "type" => type,
          "key" => key,
          "name" => key,
          "source" => artifact["source"],
          "parent" => artifact["id"],
          "layers" => ["grpc"],
          "attributes" => attributes
        }
      end

      message =
        element.("data_type", "grpc helloworld.HelloRequest", %{
          "grpc" => %{
            "message" => "helloworld.HelloRequest",
            "fields" => [%{"name" => "name", "number" => 1, "type" => "string"}]
          }
        })

      interceptor = element.("component", "grpc interceptor org.example.Log", %{})
      service = element.("component", "grpc org.example.Greeter", %{})

      link = fn type, from, to, attributes ->
        %{"type" => type, "from" => from["id"], "to" => to["id"], "attributes" => attributes}
      end

      links = [
        link.("carries", operation, message, %{"role" => "request"}),
        link.("intercepts", interceptor, service, %{"global" => true, "order" => 1})
      ]

      %{
        map
        | "elements" =>
            Enum.sort_by(map["elements"] ++ [message, interceptor, service], & &1["id"]),
          "links" => Enum.sort_by(map["links"] ++ links, &{&1["from"], &1["type"], &1["to"]})
      }
    end

    test "a data_type, and carries and intercepts links, are valid" do
      assert SdmapSpec.validate(:map, with_grpc_parts(example())) == :ok
    end

    test "a carries link names its role" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "carries"))

      assert {:error, [_]} =
               SdmapSpec.validate(:map, put_in(map, ["links", Access.at(j), "attributes"], %{}))

      assert {:error, [_]} =
               SdmapSpec.validate(
                 :map,
                 put_in(map, ["links", Access.at(j), "attributes", "role"], "both")
               )
    end

    test "a dataset carries the data type of its schema, without attributes" do
      map = with_grpc_parts(example())
      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))
      message = Enum.find(map["elements"], &(&1["type"] == "data_type"))
      key = "file - config.json"

      dataset = %{
        "id" => SdmapSpec.Id.element_id("dataset", artifact["source"], key),
        "type" => "dataset",
        "key" => key,
        "name" => "config.json",
        "source" => artifact["source"],
        "parent" => artifact["id"],
        "layers" => ["files"],
        "attributes" => %{
          "contract" => SdmapSpec.Contract.attribute("data", "file", nil, "config.json"),
          "file" => %{"path" => "config.json"}
        }
      }

      carries = %{
        "type" => "carries",
        "from" => dataset["id"],
        "to" => message["id"],
        "attributes" => %{}
      }

      map =
        %{map | "elements" => Enum.sort_by(map["elements"] ++ [dataset], & &1["id"])}
        |> Map.update!("links", &(&1 ++ [carries]))
        |> resort()

      assert SdmapSpec.validate(:map, map) == :ok

      j = Enum.find_index(map["links"], &(&1["from"] == dataset["id"]))
      role = put_in(map, ["links", Access.at(j), "attributes"], %{"role" => "request"})

      assert SdmapSpec.validate(:map, role) ==
               {:error, [{"/links/#{j}/attributes", "must be empty from a dataset"}]}
    end

    test "report carries and intercepts links between the wrong element types" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))

      carries =
        map
        |> put_in(["links", Access.at(j), "type"], "carries")
        |> put_in(["links", Access.at(j), "attributes"], %{"role" => "response"})

      assert {:error, errors} = SdmapSpec.validate(:map, carries)

      assert {"/links/#{j}",
              "must lead from an operation or a dataset to a data_type, or from an interaction to a unit or a data_type"} in errors

      intercepts = put_in(map, ["links", Access.at(j), "type"], "intercepts")
      assert {:error, errors} = SdmapSpec.validate(:map, intercepts)
      assert {"/links/#{j}", "must have a side when it leads to a contract"} in errors
    end

    test "an intercepts link leads from the code that runs to the place where it runs" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))

      # A method that runs before an operation is handled (a filter).
      filter =
        map
        |> put_in(["links", Access.at(j), "type"], "intercepts")
        |> put_in(["links", Access.at(j), "attributes"], %{
          "side" => "in",
          "phase" => "around",
          "mechanism" => "pipeline",
          "binding" => "pattern",
          "pattern" => "/owners/**",
          "order" => 10
        })
        |> resort()

      assert SdmapSpec.validate(:map, filter) == :ok

      # From an operation, or to a config_source, is not allowed.
      k = Enum.find_index(filter["links"], &(&1["attributes"]["side"] == "in"))

      reversed =
        filter
        |> update_in(["links", Access.at(k)], &%{&1 | "from" => &1["to"], "to" => &1["from"]})
        |> resort()

      assert {:error, errors} = SdmapSpec.validate(:map, reversed)
      assert Enum.any?(errors, fn {_, m} -> m == "must lead from a function or a component" end)

      assert Enum.any?(errors, fn {_, m} ->
               m == "must have a side only when it leads to a contract"
             end)
    end

    test "intercepts attributes are checked" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "intercepts"))

      for {k, v} <- [
            {"phase", "during"},
            {"mechanism", "magic"},
            {"binding", "maybe"},
            {"side", "both"},
            {"proceeds", "always"},
            {"global", false}
          ] do
        bad = put_in(map, ["links", Access.at(j), "attributes", k], v)
        assert {:error, _} = SdmapSpec.validate(:map, bad), "#{k}: #{inspect(v)}"
      end

      skips = put_in(map, ["links", Access.at(j), "attributes", "proceeds"], "never")
      assert SdmapSpec.validate(:map, skips) == :ok

      event = put_in(map, ["links", Access.at(j), "attributes", "event"], "persist")
      assert {:error, errors} = SdmapSpec.validate(:map, event)
      assert {"/links/#{j}", "must have an event only with mechanism callback"} in errors

      callback = put_in(map, ["links", Access.at(j), "attributes", "mechanism"], "callback")
      callback = put_in(callback, ["links", Access.at(j), "attributes", "event"], "persist")
      assert SdmapSpec.validate(:map, callback) == :ok

      events =
        put_in(callback, ["links", Access.at(j), "attributes", "event"], ~w(persist update))

      assert SdmapSpec.validate(:map, events) == :ok

      unsorted =
        put_in(events, ["links", Access.at(j), "attributes", "event"], ~w(update persist))

      assert {:error, errors} = SdmapSpec.validate(:map, unsorted)
      assert {"/links/#{j}", "must sort the events in event without duplicates"} in errors

      for bad <- [[], ["persist"], ["persist", "persist"], ["Persist", "update"]] do
        invalid = put_in(events, ["links", Access.at(j), "attributes", "event"], bad)
        assert {:error, _} = SdmapSpec.validate(:map, invalid), inspect(bad)
      end
    end

    test "an intercepts link may name its stage" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "intercepts"))
      at = ["links", Access.at(j), "attributes", "stage"]

      for stage <- ~w(transport dispatch invocation handling) do
        assert SdmapSpec.validate(:map, put_in(map, at, stage)) == :ok
      end

      assert {:error, _} = SdmapSpec.validate(:map, put_in(map, at, "routing"))
    end

    test "a scope narrows an intercepts link to a container" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "intercepts"))
      scope = %{"represented_by" => %{"framework" => "spring"}}

      # The example's interceptor leads to a component: no scope there.
      scoped = put_in(map, ["links", Access.at(j), "attributes", "scope"], scope)
      assert {:error, errors} = SdmapSpec.validate(:map, scoped)

      assert {"/links/#{j}",
              "must have scope.represented_by only when it leads to an artifact, a library or a namespace"} in errors

      package = Enum.find(map["elements"], &(&1["type"] == "namespace"))

      to_package =
        scoped
        |> update_in(["links", Access.at(j)], &%{&1 | "to" => package["id"]})
        |> resort()

      assert SdmapSpec.validate(:map, to_package) == :ok

      k = Enum.find_index(to_package["links"], &(&1["attributes"]["scope"] != nil))

      for bad <- [%{}, %{"represented_by" => %{}}, %{"represented_by" => %{"framework" => 1}}] do
        invalid = put_in(to_package, ["links", Access.at(k), "attributes", "scope"], bad)
        assert {:error, _} = SdmapSpec.validate(:map, invalid), inspect(bad)
      end
    end

    test "scope.objects names the classes for whose objects a method is intercepted" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "intercepts"))
      method = Enum.find(map["elements"], &(&1["type"] == "function"))

      scoped =
        put_in(map, ["links", Access.at(j), "attributes", "scope"], %{"objects" => ["a.A", "a.B"]})

      assert {:error, [{_, "must have scope.objects only when it leads to a function"}]} =
               SdmapSpec.validate(:map, scoped)

      to_method =
        scoped
        |> update_in(["links", Access.at(j)], &%{&1 | "to" => method["id"]})
        |> resort()

      assert SdmapSpec.validate(:map, to_method) == :ok

      k = Enum.find_index(to_method["links"], &(&1["attributes"]["scope"] != nil))
      at = ["links", Access.at(k), "attributes", "scope", "objects"]

      assert {:error, [{_, "must sort scope.objects"}]} =
               SdmapSpec.validate(:map, put_in(to_method, at, ["a.B", "a.A"]))

      for bad <- [[], ["a.A", "a.A"], "a.A"],
          do: assert({:error, _} = SdmapSpec.validate(:map, put_in(to_method, at, bad)))
    end

    test "scope.methods names the methods an intercepts link to a container stands for" do
      map = with_grpc_parts(example())
      j = Enum.find_index(map["links"], &(&1["type"] == "intercepts"))
      class = Enum.find(map["elements"], &(&1["type"] == "unit"))
      methods = %{"access_none" => ["final", "private", "static"], "initializers" => false}

      to_class =
        map
        |> update_in(["links", Access.at(j)], &%{&1 | "to" => class["id"]})
        |> put_in(["links", Access.at(j), "attributes", "scope"], %{"methods" => methods})
        |> resort()

      assert SdmapSpec.validate(:map, to_class) == :ok

      k = Enum.find_index(to_class["links"], &(&1["attributes"]["scope"] != nil))
      at = ["links", Access.at(k), "attributes", "scope"]

      assert {:error, [{_, "must have scope.represented_by only when it leads to" <> _}]} =
               SdmapSpec.validate(
                 :map,
                 put_in(to_class, at, %{"represented_by" => %{"a" => "b"}})
               )

      for {bad, message} <- [
            {%{}, "must name a rule in scope.methods"},
            {%{"access_any" => []}, "must name at least one value in scope.methods.access_any"},
            {%{"access_none" => ["static", "final"]},
             "must sort scope.methods.access_none without duplicates"}
          ] do
        assert {:error, [{_, ^message}]} =
                 SdmapSpec.validate(:map, put_in(to_class, at, %{"methods" => bad}))
      end

      assert {:error, _} =
               SdmapSpec.validate(:map, put_in(to_class, at ++ ["methods"], %{"other" => true}))
    end

    test "the concerns of an interceptor are sorted" do
      map = with_grpc_parts(example())
      i = Enum.find_index(map["elements"], &(&1["key"] =~ "interceptor"))

      sorted =
        put_in(map, ["elements", Access.at(i), "attributes", "aspect"], %{
          "concerns" => ["security", "transaction"],
          "mechanism" => "proxy"
        })

      assert SdmapSpec.validate(:map, sorted) == :ok

      unsorted =
        put_in(sorted, ["elements", Access.at(i), "attributes", "aspect", "concerns"], [
          "transaction",
          "security"
        ])

      assert {:error, [{path, "must be sorted"}]} = SdmapSpec.validate(:map, unsorted)
      assert path == "/elements/#{i}/attributes/aspect/concerns"
    end

    test "a reads_resource link leads from a method or a module to a resource file" do
      map = example()
      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))
      method = Enum.at(map["links"], j)["from"]

      file = %{
        "id" => SdmapSpec.Id.element_id("resource_file", artifact["source"], "rates/eur.csv"),
        "type" => "resource_file",
        "key" => "rates/eur.csv",
        "name" => "rates/eur.csv",
        "source" => artifact["source"],
        "parent" => artifact["id"],
        "layers" => ["resources"],
        "attributes" => %{}
      }

      reads = %{
        "type" => "reads_resource",
        "from" => method,
        "to" => file["id"],
        "attributes" => %{"heuristic" => true, "lines" => [12]}
      }

      valid = %{
        map
        | "elements" => Enum.sort_by(map["elements"] ++ [file], & &1["id"]),
          "links" => Enum.sort_by(map["links"] ++ [reads], &{&1["from"], &1["type"], &1["to"]})
      }

      assert SdmapSpec.validate(:map, valid) == :ok

      unit = Enum.find(map["elements"], &(&1["type"] == "unit"))

      compiled = %{
        "type" => "reads_resource",
        "from" => unit["id"],
        "to" => file["id"],
        "attributes" => %{"compile_time" => true}
      }

      from_unit = %{
        valid
        | "links" =>
            Enum.sort_by(valid["links"] ++ [compiled], &{&1["from"], &1["type"], &1["to"]})
      }

      assert SdmapSpec.validate(:map, from_unit) == :ok

      wrong = put_in(map, ["links", Access.at(j), "type"], "reads_resource")
      assert {:error, errors} = SdmapSpec.validate(:map, wrong)

      assert {"/links/#{j}", "must lead from a function or a unit to a resource_file"} in errors
    end

    # The example with two file datasets and a file trigger, and the
    # given matches links between them (by key); elements and links sorted.
    defp with_files(map, matches) do
      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))

      contract = fn type, concept, address, patterns ->
        key = SdmapSpec.Contract.key("file", nil, address)

        %{
          "id" => SdmapSpec.Id.element_id(type, artifact["source"], key),
          "type" => type,
          "key" => key,
          "name" => "file " <> address,
          "source" => artifact["source"],
          "parent" => artifact["id"],
          "layers" => ["files"],
          "attributes" => %{
            "contract" => SdmapSpec.Contract.attribute(concept, "file", nil, address),
            "file" => %{"path" => address, "patterns" => patterns}
          }
        }
      end

      files = %{
        written: contract.("dataset", "data", "/out/orders/", ["{}.csv"]),
        read: contract.("dataset", "data", "/in/orders/", ["{}.csv"]),
        arrives: contract.("trigger", "trigger", "/in/orders/", ["{}.csv"])
      }

      links =
        for {a, b, attributes} <- matches do
          [from, to] = Enum.sort([files[a]["id"], files[b]["id"]])
          %{"type" => "matches", "from" => from, "to" => to, "attributes" => attributes}
        end

      %{
        map
        | "elements" => Enum.sort_by(map["elements"] ++ Map.values(files), & &1["id"]),
          "links" => Enum.sort_by(map["links"] ++ links, &{&1["from"], &1["type"], &1["to"]})
      }
    end

    @suffix %{"basis" => "suffix", "heuristic" => true}

    test "matches links join contracts whose patterns meet" do
      map = with_files(example(), [{:written, :read, @suffix}, {:written, :arrives, @suffix}])
      assert SdmapSpec.validate(:map, map) == :ok
    end

    test "by basis namespace a gRPC method of unknown namespace meets one of a known namespace" do
      map = example()
      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))

      op = fn ns, address ->
        key = SdmapSpec.Contract.key("grpc", ns, address)

        %{
          "id" => SdmapSpec.Id.element_id("operation", artifact["source"], key),
          "type" => "operation",
          "key" => key,
          "name" => address,
          "source" => artifact["source"],
          "parent" => artifact["id"],
          "layers" => ["grpc"],
          "attributes" => %{
            "contract" => SdmapSpec.Contract.attribute("call", "grpc", ns, address)
          }
        }
      end

      unknown = op.(nil, "shop.v1.Pricing/GetQuote")

      check = fn other ->
        [from, to] = Enum.sort([unknown["id"], other["id"]])

        link = %{
          "type" => "matches",
          "from" => from,
          "to" => to,
          "attributes" => %{"basis" => "namespace", "heuristic" => true}
        }

        SdmapSpec.validate(:map, %{
          map
          | "elements" => Enum.sort_by(map["elements"] ++ [unknown, other], & &1["id"]),
            "links" => Enum.sort_by(map["links"] ++ [link], &{&1["from"], &1["type"], &1["to"]})
        })
      end

      assert check.(op.("shop", "shop.v1.Pricing/GetQuote")) == :ok
      assert {:error, [_ | _]} = check.(op.("shop", "shop.v1.Pricing/Other"))

      # Not between files, whose technology does not allow it.
      namespace = %{"basis" => "namespace", "heuristic" => true}

      assert {:error, [_ | _]} =
               SdmapSpec.validate(:map, with_files(map, [{:written, :read, namespace}]))
    end

    test "a matches link names its basis and is heuristic" do
      for attributes <- [
            %{"heuristic" => true},
            %{"basis" => "guess", "heuristic" => true},
            %{"basis" => "pattern"}
          ] do
        map = with_files(example(), [{:written, :read, attributes}])
        assert {:error, [_ | _]} = SdmapSpec.validate(:map, map)
      end
    end

    test "report a matches link against its direction or not between contracts" do
      map = with_files(example(), [{:written, :read, @suffix}])
      j = Enum.find_index(map["links"], &(&1["type"] == "matches"))
      link = Enum.at(map["links"], j)

      turned =
        put_in(map, ["links", Access.at(j)], %{link | "from" => link["to"], "to" => link["from"]})

      assert {:error, errors} = SdmapSpec.validate(:map, turned)
      assert {"/links/#{j}", "must lead from the contract with the smaller id"} in errors

      artifact = Enum.find(map["elements"], &(&1["type"] == "artifact"))
      [from, to] = Enum.sort([artifact["id"], link["to"]])
      code = put_in(map, ["links", Access.at(j)], %{link | "from" => from, "to" => to})

      assert {:error, errors} = SdmapSpec.validate(:map, code)
      assert Enum.any?(errors, &match?({_, "must lead from a contract to a contract"}, &1))
    end

    test "report a matches link between contracts of different concepts" do
      map = with_files(example(), [{:written, :read, @suffix}])
      operation = Enum.find(map["elements"], &(&1["type"] == "operation"))
      j = Enum.find_index(map["links"], &(&1["type"] == "matches"))
      link = Enum.at(map["links"], j)
      [from, to] = Enum.sort([operation["id"], link["to"]])
      mixed = put_in(map, ["links", Access.at(j)], %{link | "from" => from, "to" => to})

      assert {:error, errors} = SdmapSpec.validate(:map, mixed)

      assert Enum.any?(errors, fn {_, message} ->
               message == "must join contracts of the same technology and namespace"
             end)
    end

    test "report a maps link that does not lead from a class to a dataset" do
      map = example()
      j = Enum.find_index(map["links"], &(&1["type"] == "exposes"))
      maps = put_in(map, ["links", Access.at(j), "type"], "maps")

      assert {:error, errors} = SdmapSpec.validate(:map, maps)
      assert {"/links/#{j}", "must lead from a unit to a dataset"} in errors
    end
  end
end
