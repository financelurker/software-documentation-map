# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.MapCache do
  @moduledoc """
  Keeps the result of the analyzers between runs, so that a build of an
  unchanged snapshot does not analyze it again.

  The cache holds what the analyzers found: the elements, the links, the analyzers' status and their diagnostics, what the calls run (`SdmapReach.CallTargets`), and what the configured inferencers estimated from it, with their status. It is
  keyed by a digest of everything that result depends on (see `key/3`), so
  a hit gives exactly what an analysis would give. Everything after the
  analysis (the map document, the views) is computed on every run; the
  outputs are kept if they would come out the same (`SdmapCore.OutputCache`).

      cache/
        .gitignore        ignores everything, so that the cache is not committed
        map-<key>.bin     only the latest one is kept

  A cache file starts with a header, one line of canonical JSON with the
  cache format, the key and the SHA-256 of the rest; the rest is the entry
  in Erlang's external term format, which decodes several times faster
  than JSON. An entry is written only after its map was checked against
  the specification, so reading it checks the digest instead of every
  element (see `fetch/2`); on large maps that is the difference between
  seconds and minutes.

  The cache is not an output: it holds what the snapshot holds and needs
  the same care. A cache file is never loaded as code, and
  decoding it creates no atoms and no functions; a file that is unreadable, from
  another version or does not match its digest counts as a miss.
  """

  alias SdmapCore.{Config, Plugins, Snapshot}
  alias SdmapSdk.{Diagnostic, Element, Inference, Link}
  alias SdmapSpec.{CanonicalJson, Id}

  @format 7
  @file_name ~r/\Amap-[0-9a-f]{64}\.(json|bin)\z/

  @typedoc "What the analyzers found, as `SdmapCore.Build` records it."
  @type entry :: %{
          elements: [Element.t()],
          links: [Link.t()],
          analyzers: [%{type: String.t(), version: String.t(), status: atom()}],
          inferencers: [%{type: String.t(), version: String.t(), status: atom()}],
          inferences: [Inference.t()],
          diagnostics: [Diagnostic.t()],
          call_targets: SdmapReach.CallTargets.t()
        }

  @doc """
  The cache key: the digest of the canonical JSON of

    * the cache format,
    * the code of SDMap that analyzes: the MD5 of every module of the
      applications of the core and the analyzer, inferencer and dialect
      plugins, and of the `sdmap_`
      applications they depend on (versions alone do not change while SDMap
      is developed),
    * the configuration that the analysis depends on: the sources, the
      configured analyzers, inferencers and dialects with their options,
    * the snapshot manifest without retrieval times, which do not change
      what the analyzers find.

  The name, the outputs and the views of the configuration are not part of
  it, nor are paths outside the snapshot.

  Option `code` takes the result of `code/1` for these plugins, for a
  long-running caller that asks often: the code of a running SDMap does not
  change.
  """
  @spec key(Config.t(), Snapshot.manifest(), Plugins.t(), keyword()) :: Id.t()
  def key(config, manifest, plugins, opts \\ []) do
    Id.value_id(%{
      "format" => @format,
      "code" => Keyword.get_lazy(opts, :code, fn -> code(plugins) end),
      "analyzers" =>
        for({type, module} <- Enum.sort(plugins.analyzers), do: [type, inspect(module)]),
      "inferencers" =>
        for({type, module} <- Enum.sort(plugins.inferencers), do: [type, inspect(module)]),
      "dialects" =>
        for({type, module} <- Enum.sort(plugins.dialects), do: [type, inspect(module)]),
      "config" => %{
        "sources" =>
          for(
            %{source: s, pointer: p} <- config.sources,
            do: %{"id" => s.id, "type" => s.type, "pointer" => p}
          ),
        "analyzers" =>
          for(
            a <- config.analyzers,
            do: %{
              "type" => a.type,
              "enabled" => a.enabled,
              "options" => a.options,
              "pointer" => a.pointer
            }
          ),
        "inferencers" =>
          for(
            i <- config.inferencers,
            do: %{
              "type" => i.type,
              "enabled" => i.enabled,
              "options" => i.options,
              "pointer" => i.pointer
            }
          ),
        "dialects" =>
          for(
            d <- config.dialects,
            do: %{
              "type" => d.type,
              "enabled" => d.enabled,
              "options" => d.options,
              "pointer" => d.pointer
            }
          )
      },
      "snapshot" => without_retrieval_times(manifest)
    })
  end

  defp without_retrieval_times(manifest) do
    Map.update!(manifest, "sources", fn sources -> Enum.map(sources, &without_times/1) end)
  end

  defp without_times(source),
    do: Map.update!(source, "items", fn items -> Enum.map(items, &without_time/1) end)

  defp without_time(item), do: Map.delete(item, "retrieved_at")

  @doc "The part of the key that stands for the code of SDMap and the plugins."
  @spec code(Plugins.t()) :: [[String.t()]]
  def code(plugins),
    do:
      code_of(
        Map.values(plugins.analyzers) ++
          Map.values(plugins.inferencers) ++ Map.values(plugins.dialects)
      )

  @doc """
  The MD5 of every module of the core, of the applications of the plugin
  modules `plugin_modules` and of the `sdmap_` applications they depend on,
  sorted by module.
  """
  @spec code_of([module()]) :: [[String.t()]]
  def code_of(plugin_modules) do
    apps =
      plugin_modules
      |> Enum.map(&:application.get_application/1)
      |> Enum.flat_map(fn
        {:ok, app} -> [app]
        :undefined -> []
      end)
      |> then(&closure([:sdmap_core | &1], %{}))

    app_modules = Enum.flat_map(apps, &(Application.spec(&1, :modules) || []))

    (app_modules ++ plugin_modules)
    |> Enum.uniq()
    |> Enum.map(fn module ->
      Code.ensure_loaded(module)
      [inspect(module), md5(module)]
    end)
    |> Enum.sort()
  end

  # The application and the `sdmap_` applications it depends on, transitively.
  defp closure([], seen), do: seen |> Map.keys() |> Enum.sort()

  defp closure([app | rest], seen) do
    if Map.has_key?(seen, app) do
      closure(rest, seen)
    else
      _ = Application.load(app)
      deps = (Application.spec(app, :applications) || []) |> Enum.filter(&sdmap_app?/1)
      closure(deps ++ rest, Map.put(seen, app, true))
    end
  end

  defp sdmap_app?(app), do: app |> Atom.to_string() |> String.starts_with?("sdmap_")

  defp md5(module) do
    if function_exported?(module, :module_info, 1),
      do: module.module_info(:md5) |> Base.encode16(case: :lower),
      else: "missing"
  end

  @doc """
  Reads the entry for `key` from the cache in `dir`. `:miss` if there is
  none; `{:error, diagnostic}` (a warning) if there is one that cannot be
  used, which the caller treats as a miss.

  The entry was checked against the specification before it was written
  (see `put/3`), so reading it checks only that it is the file `put/3`
  wrote: its header names this format and key, and the SHA-256 of the rest
  matches the header. Only then is the rest decoded, with
  `:erlang.binary_to_term/2` and the option `:safe`, which creates no atoms
  and no function references; the result must be a list of elements, a
  list of links, analyzers, inferencers, inferences, diagnostics and what
  the calls run.
  """
  @spec fetch(Path.t(), Id.t()) :: {:ok, entry()} | :miss | {:error, Diagnostic.t()}
  def fetch(dir, key) do
    path = Path.join(dir, file_name(key))

    case File.read(path) do
      {:ok, data} ->
        with {:ok, body} <- verified_body(data, key),
             {:ok, entry} <- decode(body) do
          {:ok, entry}
        else
          {:error, why} ->
            {:error,
             Diagnostic.warning(
               :invalid_cache,
               "the cached map cannot be used (#{why}); analyzing again",
               %{"file" => path}
             )}
        end

      {:error, :enoent} ->
        :miss

      {:error, reason} ->
        {:error,
         Diagnostic.warning(
           :invalid_cache,
           "cannot read the cached map: #{:file.format_error(reason)}; analyzing again",
           %{"file" => path}
         )}
    end
  end

  @doc "Whether the cache in `dir` has an entry for `key` (without reading it)."
  @spec has?(Path.t(), Id.t()) :: boolean()
  def has?(dir, key), do: File.exists?(Path.join(dir, file_name(key)))

  defp file_name(key), do: "map-#{key}.bin"

  # The header is the first line, canonical JSON; the body, everything
  # after it, must have the digest the header names.
  defp verified_body(data, key) do
    with [header, body] <- :binary.split(data, "\n"),
         {:ok, %{"format" => @format, "key" => ^key, "sha256" => digest}} <- JSON.decode(header) do
      if digest == sha256(body), do: {:ok, body}, else: {:error, "the digest does not match"}
    else
      {:ok, _} -> {:error, "another format or key"}
      _ -> {:error, "no valid header"}
    end
  end

  defp sha256(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp decode(body) do
    case :erlang.binary_to_term(body, [:safe]) do
      {elements, links, analyzers, inferencers, inferences, diagnostics, targets} = term
      when is_list(elements) and is_list(links) ->
        if valid?(term),
          do:
            {:ok,
             %{
               elements: elements,
               links: links,
               analyzers: analyzers,
               inferencers: inferencers,
               inferences: inferences,
               diagnostics: diagnostics,
               call_targets: targets
             }},
          else: {:error, "invalid entry"}

      _ ->
        {:error, "invalid entry"}
    end
  rescue
    ArgumentError -> {:error, "not a valid entry"}
  end

  @statuses [:ran, :failed, :skipped, :excluded, :not_applicable]

  defp valid?({elements, links, analyzers, inferencers, inferences, diagnostics, targets}) do
    Enum.all?(elements, &match?(%Element{}, &1)) and
      Enum.all?(links, &match?(%Link{}, &1)) and
      statuses?(analyzers) and statuses?(inferencers) and
      is_list(inferences) and Enum.all?(inferences, &match?(%Inference{}, &1)) and
      is_list(diagnostics) and Enum.all?(diagnostics, &match?(%Diagnostic{}, &1)) and
      is_struct(targets, SdmapReach.CallTargets)
  end

  defp statuses?(entries) do
    is_list(entries) and
      Enum.all?(
        entries,
        &match?(
          %{type: t, version: v, status: s} when is_binary(t) and is_binary(v) and s in @statuses,
          &1
        )
      )
  end

  @doc """
  Writes the entry for `key` into the cache in `dir`, replacing older
  entries. The caller has checked that its elements and links form a
  valid map; `fetch/2` relies on it. The file is written under a temporary
  name and then renamed, so that a concurrent reader never sees a partial
  file. Returns a warning if it cannot be written; the build goes on
  without it.
  """
  @spec put(Path.t(), Id.t(), entry()) :: :ok | {:error, Diagnostic.t()}
  def put(dir, key, entry) do
    name = file_name(key)
    tmp = Path.join(dir, ".#{name}.#{System.unique_integer([:positive])}.tmp")

    with :ok <- File.mkdir_p(dir),
         :ok <- ignore_file(dir),
         :ok <- File.write(tmp, encode(key, entry)),
         :ok <- File.rename(tmp, Path.join(dir, name)) do
      prune(dir, name)
    else
      {:error, reason} ->
        _ = File.rm(tmp)

        {:error,
         Diagnostic.warning(
           :cache_not_written,
           "cannot write the map cache: #{:file.format_error(reason)}",
           %{"dir" => dir}
         )}
    end
  end

  defp ignore_file(dir) do
    path = Path.join(dir, ".gitignore")
    if File.exists?(path), do: :ok, else: File.write(path, "*\n")
  end

  # Removes every other entry, also those of earlier cache formats.
  defp prune(dir, keep) do
    for name <- ls(dir), name != keep, Regex.match?(@file_name, name) do
      _ = File.rm(Path.join(dir, name))
    end

    :ok
  end

  defp ls(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, _} -> []
    end
  end

  # A header line, canonical JSON with the format, the key and the SHA-256
  # of the body; then the body, the entry in the external term format.
  # `:deterministic` makes the same entry give the same bytes.
  defp encode(key, entry) do
    body =
      :erlang.term_to_binary(
        {entry.elements, entry.links, entry.analyzers, entry.inferencers, entry.inferences,
         entry.diagnostics, entry.call_targets},
        [:deterministic]
      )

    header = %{"format" => @format, "key" => key, "sha256" => sha256(body)}
    [CanonicalJson.encode!(header), "\n", body]
  end
end
