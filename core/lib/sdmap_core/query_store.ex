# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.QueryStore do
  @moduledoc """
  The map, indexed for `SdmapCore.Query` and kept in files, so that a
  question without a map server reads only what it needs: milliseconds
  instead of loading and projecting the whole map, which takes most of a
  minute on large maps.

  `sdmap build` and `sdmap run` write it into the cache directory once per
  map and views, next to the map cache:

      cache/
        index-<id>/
          manifest.json   format, map cache key, views, and the size and
                          SHA-256 of every file
          meta.bin        the analyzers' status and the diagnostics of the map
          whole/          the index of the whole map
          0/, 1/, …       the index of each view, in the order of the views,
                          with the shadows of the view

  Each index is an `SdmapCore.Query.Index` in files (see
  `SdmapCore.Query.Index.Files`). `<id>` is the digest of the format, the
  map cache key and the configured views, so a store is never used for
  another map or other views. Only the latest store is kept.

  Opening a store checks the manifest and that every file has its size;
  reading checks each row it reads (see `SdmapCore.Query.Index.Files`).
  Checking every file's SHA-256 would cost more than the question: the
  digests are recorded for whoever wants to check them. A store that
  cannot be used is reported as `invalid_cache`, and the caller answers
  from the map cache instead.
  """

  alias SdmapCore.{Config, MapCache, Plugins, Snapshot}
  alias SdmapCore.Query.{Dispatched, Index}
  alias SdmapCore.Query.Index.Files
  alias SdmapSdk.{Diagnostic, Element, Link}
  alias SdmapSpec.{CanonicalJson, Id}

  @format 8
  @dir ~r/\A\.?index-[0-9a-f]{64}(\.\d+\.tmp)?\z/

  @typedoc """
  How a view projects the map, as `SdmapCore.MapServer` takes it: the
  elements and links in the view, and optionally the elements the view
  shows in place of others (their shadows).
  """
  @type project ::
          ([Element.t()], [Link.t()], map() ->
             {[Element.t()], [Link.t()]}
             | {[Element.t()], [Link.t()], %{String.t() => String.t()}})

  @typedoc """
  An open store: the map cache key, the map head (as in the map document,
  without elements and links), the diagnostics of the map, the numbers of
  elements and links, the index of the whole map, and per view the view
  and its index. `close/1` closes its files.
  """
  @type t :: %{
          key: String.t(),
          map: map(),
          elements: non_neg_integer(),
          links: non_neg_integer(),
          diagnostics: [Diagnostic.t()],
          index: Index.t(),
          views: [%{view: SdmapSdk.Output.Input.view(), index: Index.t()}]
        }

  @doc "Whether `name` is a folder of a store, or a temporary one, in the cache directory."
  @spec own_file?(String.t()) :: boolean()
  def own_file?(name), do: Regex.match?(@dir, name)

  @doc """
  Writes the store of the map `built` (see `SdmapCore.Build.map/3`) for the
  configuration's views, unless it is there already, and removes older
  ones. `project` projects the map onto a view. Does nothing without a
  cache. Returns a warning if the store cannot be written; the build goes
  on without it.
  """
  @spec put(Config.t(), map(), project()) :: :ok | {:error, Diagnostic.t()}
  def put(%Config{cache_dir: nil}, _built, _project), do: :ok
  def put(_config, %{key: nil}, _project), do: :ok

  def put(config, built, project) do
    name = dir_name(config, built.key)
    dir = Path.join(config.cache_dir, name)

    if File.exists?(Path.join(dir, "manifest.json")) do
      prune(config.cache_dir, name)
    else
      tmp = Path.join(config.cache_dir, ".#{name}.#{System.unique_integer([:positive])}.tmp")

      with :ok <- write(tmp, config, built, project),
           {:ok, _} <- File.rm_rf(dir),
           :ok <- File.rename(tmp, dir) do
        prune(config.cache_dir, name)
      else
        {:error, reason, _file} -> failed(tmp, config, reason)
        {:error, reason} -> failed(tmp, config, reason)
      end
    end
  end

  @doc "Whether the store of the map `key` with the configuration's views is in the cache."
  @spec written?(Config.t(), String.t()) :: boolean()
  def written?(config, key),
    do: File.exists?(Path.join([config.cache_dir, dir_name(config, key), "manifest.json"]))

  defp failed(tmp, config, reason) do
    File.rm_rf(tmp)

    {:error,
     Diagnostic.warning(
       :cache_not_written,
       "cannot write the query index: #{format_error(reason)}",
       %{"dir" => config.cache_dir}
     )}
  end

  defp format_error(reason) when is_atom(reason), do: :file.format_error(reason)
  defp format_error(reason), do: inspect(reason)

  defp write(tmp, config, built, project) do
    %{elements: elements, links: links} = built
    views = SdmapCore.Build.views(config.views, elements, links)
    # What the dispatched calls reach is found in the whole map and goes
    # with the links into every view.
    marked = Dispatched.mark(links, built.call_targets)

    with true <- Enum.all?(elements, &(byte_size(&1.id) == 64)) || {:error, :invalid_ids},
         :ok <- File.mkdir_p(Path.join(tmp, "whole")),
         :ok <- Index.write(Path.join(tmp, "whole"), elements, marked),
         :ok <- write_views(tmp, views, elements, marked, project),
         :ok <- File.write(Path.join(tmp, "meta.bin"), meta(built)) do
      File.write(Path.join(tmp, "manifest.json"), manifest(tmp, built.key, views))
    end
  end

  defp write_views(tmp, views, elements, links, project) do
    views
    |> Enum.with_index()
    |> Enum.reduce_while(:ok, fn {view, i}, :ok ->
      {in_view, view_links, shadows} =
        case project.(elements, links, view) do
          {in_view, view_links} -> {in_view, view_links, %{}}
          {_, _, _} = projected -> projected
        end

      dir = Path.join(tmp, Integer.to_string(i))
      rows = for {id, shown} <- shadows, do: {{:shadow, id}, shown}

      with :ok <- File.mkdir_p(dir),
           :ok <- Index.write(dir, in_view, view_links, rows) do
        {:cont, :ok}
      else
        error -> {:halt, error}
      end
    end)
  end

  # The analyzers' status and the map's own diagnostics, without the
  # cache's, which belong to the build that wrote the store.
  defp meta(built) do
    diagnostics =
      Enum.reject(built.diagnostics, &(&1.code in [:invalid_cache, :cache_not_written]))

    counts = {length(built.elements), length(built.links)}
    :erlang.term_to_binary({built.map["analyzers"], diagnostics, counts}, [:deterministic])
  end

  defp manifest(tmp, key, views) do
    files =
      for path <- Path.wildcard(Path.join(tmp, "**/*.{bin,idx}")), into: %{} do
        data = File.read!(path)

        {Path.relative_to(path, tmp), %{"size" => byte_size(data), "sha256" => sha256(data)}}
      end

    CanonicalJson.encode!(%{
      "format" => @format,
      "map" => key,
      "views" => Enum.map(views, &view_json/1),
      "files" => files
    })
  end

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp view_json(view),
    do: %{"name" => view.name, "layers" => view.layers, "abstractions" => view.abstractions}

  defp dir_name(config, key) do
    views =
      if config.views,
        do:
          for(
            v <- config.views,
            do: %{
              "name" => v.name,
              "layers" => v.layers,
              "abstractions" => if(v.abstractions == :all, do: "all", else: v.abstractions)
            }
          )

    "index-" <> Id.value_id(%{"format" => @format, "map" => key, "views" => views})
  end

  # Removes every other store, and temporary ones left by a failed build.
  defp prune(cache_dir, keep) do
    for name <- ls(cache_dir), name != keep, own_file?(name), not tmp?(name) do
      File.rm_rf(Path.join(cache_dir, name))
    end

    :ok
  end

  defp tmp?(name), do: String.ends_with?(name, ".tmp")

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, _} -> []
    end
  end

  @doc """
  Opens the store of the configuration's map, as the map cache key of the
  current snapshot, configuration and code names it (`code` as for
  `SdmapCore.MapCache.key/4`). `:miss` if there is none, `{:error,
  diagnostic}` (a warning) if it cannot be used. Option `memory`: the
  store is read into memory, and any process may read it (see
  `SdmapCore.Query.Index.Files.open/3`).
  """
  @spec open(Config.t(), Plugins.t(), keyword()) :: {:ok, t()} | :miss | {:error, Diagnostic.t()}
  def open(config, plugins, opts \\ [])
  def open(%Config{cache_dir: nil}, _plugins, _opts), do: :miss

  def open(config, plugins, opts) do
    with {:ok, snapshot} <- read_manifest(config),
         key = MapCache.key(config, snapshot, plugins, Keyword.take(opts, [:code])),
         dir = Path.join(config.cache_dir, dir_name(config, key)),
         {:ok, manifest} <- read_store_manifest(dir, key) do
      case open_parts(dir, manifest, Keyword.take(opts, [:memory])) do
        {:ok, store} ->
          store = Map.update!(store, :map, &Map.merge(SdmapCore.Build.head(config, snapshot), &1))
          {:ok, Map.put(store, :key, key)}

        {:error, why} ->
          {:error,
           Diagnostic.warning(
             :invalid_cache,
             "the query index cannot be used (#{why}); reading the map cache",
             %{"dir" => dir}
           )}
      end
    end
  end

  defp read_manifest(config) do
    case Snapshot.read_manifest(config.snapshot_dir) do
      {:ok, manifest} -> {:ok, manifest}
      {:error, _} -> :miss
    end
  end

  defp read_store_manifest(dir, key) do
    case File.read(Path.join(dir, "manifest.json")) do
      {:ok, data} ->
        case JSON.decode(data) do
          {:ok, %{"format" => @format, "map" => ^key, "views" => views, "files" => files} = m}
          when is_list(views) and is_map(files) ->
            {:ok, m}

          _ ->
            {:error,
             Diagnostic.warning(
               :invalid_cache,
               "the query index cannot be used (its manifest is invalid); reading the map cache",
               %{"dir" => dir}
             )}
        end

      {:error, _} ->
        :miss
    end
  end

  defp open_parts(dir, manifest, opts) do
    sizes = fn part ->
      for {path, %{"size" => size}} when is_integer(size) <- manifest["files"],
          Path.dirname(path) == part,
          into: %{},
          do: {Path.basename(path), size}
    end

    with {:ok, views} <- views(manifest["views"]),
         {:ok, {analyzers, diagnostics, {elements, links}}} <- meta(dir, manifest),
         {:ok, whole} <- Index.open(Path.join(dir, "whole"), sizes.("whole"), opts) do
      case open_views(dir, views, sizes, opts) do
        {:ok, views} ->
          {:ok,
           %{
             map: %{"analyzers" => analyzers},
             diagnostics: diagnostics,
             elements: elements,
             links: links,
             index: whole,
             views: views
           }}

        {:error, why} ->
          Index.delete(whole)
          {:error, why}
      end
    end
  end

  # Opens the index of each view; on failure closes those already open.
  defp open_views(dir, views, sizes, opts) do
    views
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {view, i}, {:ok, acc} ->
      part = Integer.to_string(i)

      case Index.open(Path.join(dir, part), sizes.(part), opts) do
        {:ok, index} ->
          {:cont, {:ok, [%{view: view, index: index} | acc]}}

        {:error, _} = error ->
          Enum.each(acc, &Index.delete(&1.index))
          {:halt, error}
      end
    end)
    |> case do
      {:ok, opened} -> {:ok, Enum.reverse(opened)}
      error -> error
    end
  end

  defp views(views) do
    if Enum.all?(views, &view?/1),
      do:
        {:ok,
         for(
           v <- views,
           do: %{name: v["name"], layers: v["layers"], abstractions: v["abstractions"]}
         )},
      else: {:error, "a view of another form"}
  end

  defp view?(%{"name" => name, "layers" => layers, "abstractions" => abstractions}),
    do: is_binary(name) and strings?(layers) and strings?(abstractions)

  defp view?(_view), do: false

  defp strings?(list), do: is_list(list) and Enum.all?(list, &is_binary/1)

  defp meta(dir, manifest) do
    with %{"size" => size, "sha256" => digest} <- manifest["files"]["meta.bin"],
         {:ok, data} <- File.read(Path.join(dir, "meta.bin")),
         true <- byte_size(data) == size and sha256(data) == digest,
         {analyzers, diagnostics, {elements, links} = counts}
         when is_list(analyzers) and is_list(diagnostics) and is_integer(elements) and
                elements >= 0 and is_integer(links) and links >= 0 <-
           :erlang.binary_to_term(data, [:safe]),
         true <- Enum.all?(diagnostics, &match?(%Diagnostic{}, &1)) do
      {:ok, {analyzers, diagnostics, counts}}
    else
      _ -> {:error, "meta.bin is invalid"}
    end
  rescue
    ArgumentError -> {:error, "meta.bin is invalid"}
  end

  @doc "Closes the files of the store."
  @spec close(t()) :: :ok
  def close(store) do
    Index.delete(store.index)
    Enum.each(store.views, &Index.delete(&1.index))
  end

  @doc """
  Runs `fun` with the store; a damaged index file found while reading
  (`SdmapCore.Query.Index.Files.Invalid`) becomes `{:error, diagnostic}`.
  The store is closed afterwards.
  """
  @spec with_store(t(), (t() -> result)) :: result | {:error, Diagnostic.t()} when result: term()
  def with_store(store, fun) do
    fun.(store)
  rescue
    e in Files.Invalid ->
      {:error, Diagnostic.warning(:invalid_cache, e.message <> "; reading the map cache", %{})}
  after
    close(store)
  end
end
