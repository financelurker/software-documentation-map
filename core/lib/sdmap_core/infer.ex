# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only

defmodule SdmapCore.Infer do
  @moduledoc """
  The inference stage of the build: after the analyzers, the inferencers
  that the configuration lists (`SdmapSdk.Inferencer`) estimate what the
  sources do not say for certain. Their estimates (`SdmapSdk.Inference`) go
  into the map's `inferences`, apart from the elements and links.

  Without listed inferencers nothing runs, and the map has no
  `inferencers` and no `inferences`.

  The enabled inferencers run one after another, sorted by type. Each gets
  the elements and links in map order, the estimates of the ones before it
  sorted by id, and its options. Its result is checked before it is taken:
  every estimate must be an `SdmapSdk.Inference` of a known kind, with an
  integer value from 0 to 100, the id `SdmapSpec.Id.inference_id/3` gives,
  sorted elements of the map (two for `similar` and `match`, at least two for
  `family`), and an id no other estimate has. A failing or crashing
  inferencer, or an invalid result, is reported and left out (`failed`);
  the build goes on. A disabled one is not recorded.
  """

  require Logger

  alias SdmapCore.{Config, Isolated, Plugins}
  alias SdmapSdk.{Diagnostic, Element, Inference, Inferencer, Link}

  @kinds ["similar", "family", "match"]

  @typedoc "What the inference stage gives: the inferencers' status, the estimates, the warnings."
  @type result :: %{
          inferencers: [%{type: String.t(), version: String.t(), status: :ran | :failed}],
          inferences: [Inference.t()],
          diagnostics: [Diagnostic.t()]
        }

  @doc "Runs the enabled inferencers of `config` on the elements and links of the map."
  @spec run(Config.t(), Plugins.t(), [Element.t()], [Link.t()]) :: result()
  def run(config, plugins, elements, links) do
    element_ids = MapSet.new(elements, & &1.id)

    initial = %{inferencers: [], inferences: %{}, diagnostics: []}

    state =
      config.inferencers
      |> Enum.filter(& &1.enabled)
      |> Enum.sort_by(& &1.type)
      |> Enum.reduce(initial, fn inferencer, state ->
        module = Map.fetch!(plugins.inferencers, inferencer.type)
        run_one(state, inferencer, module, elements, links, element_ids)
      end)

    %{
      inferencers: Enum.reverse(state.inferencers),
      inferences: state.inferences |> Map.values() |> Enum.sort_by(& &1.id),
      diagnostics: state.diagnostics
    }
  end

  defp run_one(state, inferencer, module, elements, links, element_ids) do
    loc = %{"inferencer" => inferencer.type, "pointer" => inferencer.pointer}

    input = %Inferencer.Input{
      elements: elements,
      links: links,
      inferences: state.inferences |> Map.values() |> Enum.sort_by(& &1.id),
      options: inferencer.options
    }

    started = System.monotonic_time(:millisecond)
    result = call(module, input, loc)

    Logger.info(
      "inferencer #{inferencer.type} took #{System.monotonic_time(:millisecond) - started} ms"
    )

    {status, inferences, diagnostics} =
      with {:ok, %Inferencer.Result{} = r} <- result,
           :ok <- check(r.inferences, state.inferences, element_ids, loc) do
        new = Map.new(r.inferences, &{&1.id, &1})
        {:ran, Map.merge(state.inferences, new), Enum.map(r.diagnostics, &locate(&1, loc))}
      else
        {:error, diagnostics} -> {:failed, state.inferences, diagnostics}
      end

    entry = %{type: inferencer.type, version: version(module), status: status}

    %{
      inferencers: [entry | state.inferencers],
      inferences: inferences,
      diagnostics: state.diagnostics ++ diagnostics
    }
  end

  defp call(module, input, loc) do
    case Isolated.run(input, &module.infer/1) do
      {:ok, {:ok, %Inferencer.Result{} = r}} ->
        if Enum.all?(r.diagnostics, &match?(%Diagnostic{}, &1)),
          do: {:ok, r},
          else: invalid("a diagnostic is not an SdmapSdk.Diagnostic", loc)

      {:ok, {:error, %Diagnostic{} = d}} ->
        {:error, [locate(d, loc)]}

      {:crashed, message} ->
        {:error,
         [Diagnostic.error(:inferencer_crashed, "the inferencer failed: #{message}", loc)]}

      {:ok, other} ->
        {:error,
         [
           Diagnostic.error(
             :invalid_inferencer_result,
             "the inferencer returned #{inspect(other, limit: 3)}",
             loc
           )
         ]}
    end
  end

  defp check(inferences, earlier, element_ids, loc) do
    cond do
      not is_list(inferences) ->
        invalid("the inferences are not a list", loc)

      not Enum.all?(inferences, &valid?(&1, element_ids)) ->
        invalid(
          "an estimate is not a valid SdmapSdk.Inference of elements of the map",
          loc
        )

      length(Enum.uniq_by(inferences, & &1.id)) != length(inferences) or
          Enum.any?(inferences, &Map.has_key?(earlier, &1.id)) ->
        invalid("two estimates have the same id", loc)

      true ->
        :ok
    end
  end

  defp valid?(%Inference{} = i, element_ids) do
    i.kind in @kinds and value?(i.value) and elements?(i.kind, i.elements, element_ids) and
      name?(i.method) and text?(i.model) and is_map(i.attributes) and
      i.id == SdmapSpec.Id.inference_id(i.kind, i.elements, i.method)
  end

  defp valid?(_other, _element_ids), do: false

  defp value?(value), do: is_integer(value) and value in 0..100
  defp text?(text), do: is_binary(text) and text != ""

  # Sorted, without repeats, elements of the map: two for `similar` and
  # `match`, at least two for `family`.
  defp elements?(kind, elements, element_ids) when is_list(elements) do
    elements == Enum.sort(elements) and length(Enum.uniq(elements)) == length(elements) and
      elements_count?(kind, length(elements)) and
      Enum.all?(elements, &MapSet.member?(element_ids, &1))
  end

  defp elements?(_kind, _elements, _element_ids), do: false

  defp elements_count?(kind, n) when kind in ["similar", "match"], do: n == 2
  defp elements_count?("family", n), do: n >= 2

  defp name?(method),
    do: is_binary(method) and Regex.match?(~r/\A[a-z][a-z0-9_-]{0,63}\z/, method)

  defp invalid(message, loc) do
    {:error,
     [
       Diagnostic.error(
         :invalid_inference_result,
         "the inferencer's result was left out: #{message}",
         loc
       )
     ]}
  end

  defp locate(%Diagnostic{} = d, loc), do: %{d | location: Map.merge(loc, d.location)}

  # The version of the application that the plugin module belongs to.
  defp version(module) do
    with {:ok, app} <- :application.get_application(module),
         vsn when is_list(vsn) <- Application.spec(app, :vsn) do
      List.to_string(vsn)
    else
      _ -> "unknown"
    end
  end
end
