# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.MapCacheTest do
  use ExUnit.Case, async: true

  import SdmapCore.TestHelper

  alias SdmapCore.{Config, MapCache, Plugins, Snapshot}

  @moduletag :tmp_dir

  defp acquired(dir, overrides \\ %{}) do
    path = write_config(dir, overrides)
    {:ok, _} = SdmapCore.acquire(path, plugins(), now: now())
    path
  end

  defp key(path) do
    {:ok, config} = Config.load(path)
    {:ok, manifest} = Snapshot.read_manifest(config.snapshot_dir)
    MapCache.key(config, manifest, Plugins.new(plugins()))
  end

  # The map cache's files, without the entries of the output cache.
  defp cache_files(dir) do
    dir
    |> Path.join("sdmap/cache")
    |> File.ls!()
    |> Enum.reject(&(String.starts_with?(&1, "output-") or &1 == "views.txt"))
    |> Enum.sort()
  end

  test "a second build takes the analysis from the cache and gives the same output", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    assert {:ok, first} = SdmapCore.build(path, plugins())
    outputs = tree(Path.join(dir, "out"))
    assert [".gitignore", "map-" <> _] = cache_files(dir)
    assert File.read!(Path.join(dir, "sdmap/cache/.gitignore")) == "*\n"

    # Without the snapshot's blobs, only the cache can give the same map.
    File.rm_rf!(Path.join(dir, "snapshot/blobs"))
    assert {:ok, second} = SdmapCore.build(path, plugins())
    assert second.map == first.map
    assert second.diagnostics == first.diagnostics
    assert tree(Path.join(dir, "out")) == outputs

    # cache: false analyzes again, which now fails to read the snapshot.
    assert {:ok, third} = SdmapCore.build(path, plugins(), cache: false)
    assert Enum.any?(third.diagnostics, &(&1.severity == :error))
  end

  test "cache: :only takes the map from the cache or fails with no_map", %{tmp_dir: dir} do
    path = acquired(dir)
    assert {:error, [%{code: :no_map}]} = SdmapCore.build_map(path, plugins(), cache: :only)
    refute File.exists?(Path.join(dir, "sdmap/cache"))

    {:ok, built} = SdmapCore.build(path, plugins())
    assert {:ok, _config, cached} = SdmapCore.build_map(path, plugins(), cache: :only)
    assert cached.map == built.map
  end

  test "the cache file has a header with the digest of its entry", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, built} = SdmapCore.build(path, plugins())
    [_, name] = cache_files(dir)

    [header, body] =
      dir |> Path.join("sdmap/cache/" <> name) |> File.read!() |> String.split("\n", parts: 2)

    assert %{"format" => 7, "key" => key, "sha256" => digest} = JSON.decode!(header)
    assert header == SdmapSpec.CanonicalJson.encode!(JSON.decode!(header))
    assert name == "map-#{key}.bin"
    assert digest == :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)

    {elements, links, _analyzers, [], [], _diagnostics, targets} =
      :erlang.binary_to_term(body, [:safe])

    {:ok, _config, map} = SdmapCore.build_map(path, plugins(), cache: false)
    assert targets == map.call_targets
    assert Enum.map(elements, &SdmapSdk.Element.to_json/1) == built.map["elements"]
    assert Enum.map(links, &SdmapSdk.Link.to_json/1) == built.map["links"]
  end

  test "an entry of an earlier format is replaced", %{tmp_dir: dir} do
    path = acquired(dir)
    File.mkdir_p!(Path.join(dir, "sdmap/cache"))
    old = Path.join(dir, "sdmap/cache/map-#{key(path)}.json")
    File.write!(old, "{}")
    {:ok, _} = SdmapCore.build(path, plugins())
    refute File.exists?(old)
    assert [".gitignore", "map-" <> _] = cache_files(dir)
  end

  test "the cache file is canonical and the same for the same input", %{tmp_dir: dir} do
    one = Path.join(dir, "one")
    two = Path.join(dir, "two")

    for d <- [one, two] do
      File.mkdir_p!(d)
      {:ok, _} = d |> acquired() |> SdmapCore.build(plugins())
    end

    assert tree(Path.join(one, "sdmap/cache")) == tree(Path.join(two, "sdmap/cache"))
  end

  test "the key ignores retrieval times, the name, outputs and views", %{tmp_dir: dir} do
    path = acquired(dir)
    base = key(path)

    {:ok, _} = SdmapCore.acquire(path, plugins(), now: fn -> ~U[2027-01-01 00:00:00Z] end)
    assert key(path) == base

    write_config(dir, %{
      "name" => "Other",
      "outputs" => [%{"type" => "lines", "path" => "elsewhere"}],
      "views" => [%{"name" => "v"}]
    })

    assert key(path) == base
  end

  test "the key changes with the snapshot, the sources and the analyzers' options", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    base = key(path)

    write_config(dir, %{
      "analyzers" => [%{"type" => "dependent"}, %{"type" => "fake", "options" => %{"x" => 1}}]
    })

    assert key(path) != base

    # The same sources in another order: their pointers in the key change.
    write_config(dir, %{
      "sources" => [
        %{
          "id" => "a",
          "type" => "fake",
          "mode" => "refreshed",
          "options" => %{"items" => %{"p.Q" => ""}}
        },
        %{
          "id" => "b",
          "type" => "fake",
          "mode" => "refreshed",
          "options" => %{"items" => %{"x.Y" => "x.Z", "x.Z" => ""}}
        }
      ]
    })

    assert key(path) != base

    write_config(dir, %{"dialects" => [%{"type" => "zeta", "options" => %{"x" => 1}}]})
    assert key(path) != base

    path = write_config(dir)
    assert key(path) == base

    path =
      acquired(dir, %{
        "sources" => [
          %{
            "id" => "a",
            "type" => "fake",
            "mode" => "refreshed",
            "options" => %{"items" => %{"other" => ""}}
          }
        ]
      })

    assert key(path) != base
  end

  test "a broken, foreign or tampered cache file is reported and the snapshot analyzed again", %{
    tmp_dir: dir
  } do
    path = acquired(dir)
    {:ok, first} = SdmapCore.build(path, plugins())
    [_, file] = cache_files(dir)
    file = Path.join(dir, "sdmap/cache/" <> file)
    valid = File.read!(file)
    [header, body] = String.split(valid, "\n", parts: 2)
    header = JSON.decode!(header)

    {elements, links, analyzers, inferencers, inferences, diagnostics, targets} =
      :erlang.binary_to_term(body)

    # A file with this header and body; with the body's own digest unless
    # the header names another.
    file_with = fn header_changes, term ->
      body = :erlang.term_to_binary(term)
      digest = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
      JSON.encode!(Map.merge(%{header | "sha256" => digest}, header_changes)) <> "\n" <> body
    end

    entry = {elements, links, analyzers, inferencers, inferences, diagnostics, targets}
    [element | _] = elements

    broken = [
      "not a cache file",
      "{}\nno header",
      String.slice(valid, 0, div(byte_size(valid), 2)),
      file_with.(%{"format" => 2}, entry),
      file_with.(%{"key" => String.duplicate("0", 64)}, entry),
      file_with.(
        %{"sha256" => header["sha256"]},
        {[], links, analyzers, inferencers, inferences, diagnostics, targets}
      ),
      JSON.encode!(%{
        header
        | "sha256" => :crypto.hash(:sha256, "x") |> Base.encode16(case: :lower)
      }) <>
        "\nx",
      file_with.(
        %{},
        {[Map.from_struct(element)], links, analyzers, inferencers, inferences, diagnostics,
         targets}
      ),
      file_with.(
        %{},
        {elements, links, [%{type: "fake"}], inferencers, inferences, diagnostics, targets}
      ),
      file_with.(
        %{},
        {elements, links, analyzers, [%{type: "fake"}], inferences, diagnostics, targets}
      ),
      file_with.(
        %{},
        {elements, links, analyzers, inferencers, [%{id: "x"}], diagnostics, targets}
      ),
      file_with.(%{}, {elements, %{}, analyzers, inferencers, inferences, diagnostics, targets}),
      file_with.(%{}, {elements, links, analyzers, inferencers, inferences, diagnostics, %{}}),
      file_with.(%{}, {elements, links, analyzers, diagnostics}),
      file_with.(%{}, [elements, links])
    ]

    # A term with an atom that does not exist is refused by :safe.
    unknown_atom =
      header
      |> Map.put("sha256", "")
      |> then(fn _ ->
        body =
          :erlang.term_to_binary(
            {elements, links, analyzers, inferencers, inferences, diagnostics, targets}
          )
          |> :binary.replace(<<"ran">>, <<"zzq">>)

        digest = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
        JSON.encode!(%{header | "sha256" => digest}) <> "\n" <> body
      end)

    for content <- [unknown_atom | broken] do
      File.write!(file, content)
      assert {:ok, report} = SdmapCore.build(path, plugins())
      assert [%{code: :invalid_cache, severity: :warning} | rest] = report.diagnostics
      assert rest == first.diagnostics
      assert report.map == first.map
      # The analysis replaced the file.
      assert File.read!(file) == valid
    end
  end

  test "a cache that cannot be written is reported and the build goes on", %{tmp_dir: dir} do
    path = acquired(dir, %{"cache" => "blocked"})
    File.write!(Path.join(dir, "blocked"), "a file, not a folder")
    assert {:ok, report} = SdmapCore.build(path, plugins())
    assert Enum.any?(report.diagnostics, &(&1.code == :cache_not_written))
    assert length(report.map["elements"]) == 8
  end

  test "only the latest cache entry is kept", %{tmp_dir: dir} do
    path = acquired(dir)
    {:ok, _} = SdmapCore.build(path, plugins())
    [_, old] = cache_files(dir)
    File.write!(Path.join(dir, "sdmap/cache/keep-me.txt"), "")

    write_config(dir, %{
      "analyzers" => [%{"type" => "dependent"}, %{"type" => "fake", "options" => %{"x" => 1}}]
    })

    {:ok, _} = SdmapCore.build(path, plugins())
    assert [".gitignore", "keep-me.txt", "map-" <> _ = new] = cache_files(dir)
    assert new != old
  end

  test "the configured cache path must not overlap the snapshot or an output", %{tmp_dir: dir} do
    path = write_config(dir, %{"cache" => "snapshot/cache"})
    assert {:error, [%{code: :invalid_config} = d]} = Config.load(path)
    assert d.location["pointer"] == "/cache"

    path = write_config(dir, %{"cache" => "out"})
    assert {:error, [_, _]} = Config.load(path)
  end
end
