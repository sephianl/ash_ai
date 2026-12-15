# SPDX-FileCopyrightText: 2026 ash_ai contributors <https://github.com/ash-project/ash_ai/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshAi.Tool.PageSizeTest do
  use ExUnit.Case, async: true

  alias __MODULE__.{Domain, KeysetResource, OffsetResource}

  defmodule KeysetResource do
    use Ash.Resource, domain: Domain, data_layer: Ash.DataLayer.Ets

    ets do
      private? true
    end

    attributes do
      uuid_v7_primary_key :id
      attribute :name, :string, public?: true
    end

    actions do
      defaults create: [:name]

      read :read do
        primary? true
        pagination keyset?: true, default_limit: 3
      end
    end
  end

  defmodule OffsetResource do
    use Ash.Resource, domain: Domain, data_layer: Ash.DataLayer.Ets

    ets do
      private? true
    end

    attributes do
      uuid_v7_primary_key :id
      attribute :name, :string, public?: true
    end

    actions do
      defaults create: [:name]

      read :read do
        primary? true
        pagination offset?: true, default_limit: 3
      end
    end
  end

  defmodule Domain do
    use Ash.Domain, extensions: [AshAi]

    resources do
      resource KeysetResource
      resource OffsetResource
    end

    tools do
      tool :read_keyset, KeysetResource, :read
      tool :read_keyset_tight, KeysetResource, :read, max_page_bytes: 150
      tool :read_keyset_tiny, KeysetResource, :read, max_page_bytes: 10
      tool :read_offset_tight, OffsetResource, :read, max_page_bytes: 150
    end
  end

  @sort [%{"field" => "name", "direction" => "asc"}]
  @names for letter <- ~w(a b c), do: String.duplicate(letter, 40)

  setup do
    for resource <- [KeysetResource, OffsetResource], name <- @names do
      Ash.create!(resource, %{name: name}, domain: Domain)
    end

    {_tools, registry} =
      AshAi.build_tools_and_registry(
        actions: [{KeysetResource, :*}, {OffsetResource, :*}],
        strict: false
      )

    %{registry: registry}
  end

  test "a page that fits the cap holds every record asked for", %{registry: registry} do
    page = call(registry, "read_keyset", %{})

    assert names(page) == ~w(a b c)
    assert page["has_more"] == false
  end

  test "a forward page ends before it passes the cap, and its cursor picks up from there",
       %{registry: registry} do
    first = call(registry, "read_keyset_tight", %{})
    assert names(first) == ~w(a)
    assert first["has_more"] == true

    second = call(registry, "read_keyset_tight", %{"after" => first["end_keyset"]})
    assert names(second) == ~w(b)
    assert second["has_more"] == true

    third = call(registry, "read_keyset_tight", %{"after" => second["end_keyset"]})
    assert names(third) == ~w(c)
    assert third["has_more"] == false
  end

  test "a backward page keeps the records nearest its cursor, so none is skipped",
       %{registry: registry} do
    last = call(registry, "read_keyset", %{"limit" => 1, "after" => cursor_after(registry, 2)})
    assert names(last) == ~w(c)

    before_c = call(registry, "read_keyset_tight", %{"before" => last["start_keyset"]})
    assert names(before_c) == ~w(b)
    assert before_c["has_more"] == true

    before_b = call(registry, "read_keyset_tight", %{"before" => before_c["start_keyset"]})
    assert names(before_b) == ~w(a)
  end

  test "an offset page that ends early points next_offset at the first record it left out",
       %{registry: registry} do
    first = call(registry, "read_offset_tight", %{})
    assert names(first) == ~w(a)
    assert first["has_more"] == true
    assert first["next_offset"] == 1

    last = call(registry, "read_offset_tight", %{"offset" => 2})
    assert names(last) == ~w(c)
    assert last["has_more"] == false
    assert last["next_offset"] == nil
  end

  test "a record larger than the cap still comes back, alone", %{registry: registry} do
    page = call(registry, "read_keyset_tiny", %{})

    assert names(page) == ~w(a)
    assert page["has_more"] == true
  end

  defp cursor_after(registry, count) do
    call(registry, "read_keyset", %{"limit" => count})["end_keyset"]
  end

  defp call(registry, tool, arguments) do
    {:ok, json, _page} =
      registry[tool].(Map.put(arguments, "sort", @sort), %{actor: nil, tenant: nil})

    Jason.decode!(json)
  end

  defp names(page), do: Enum.map(page["results"], &String.first(&1["name"]))
end
