# SPDX-FileCopyrightText: 2024 ash_ai contributors <https://github.com/ash-project/ash_ai/graphs/contributors>
#
# SPDX-License-Identifier: MIT

defmodule AshAi.Mcp.ListToolsForActorTest do
  use ExUnit.Case, async: true
  import Plug.Test

  alias AshAi.Mcp.Router
  alias __MODULE__.{Domain, Secret}

  defmodule Secret do
    use Ash.Resource,
      domain: Domain,
      data_layer: Ash.DataLayer.Ets,
      authorizers: [Ash.Policy.Authorizer],
      validate_domain_inclusion?: false

    attributes do
      uuid_primary_key :id
      attribute :name, :string, public?: true
    end

    actions do
      defaults [:read]
    end

    policies do
      policy action_type(:read) do
        authorize_if actor_attribute_equals(:role, :admin)
      end
    end
  end

  defmodule Domain do
    use Ash.Domain, extensions: [AshAi], validate_config_inclusion?: false

    resources do
      resource Secret
    end

    tools do
      tool :list_secrets, Secret, :read
    end
  end

  setup do
    otp_app = :"ash_ai_list_tools_for_actor_#{System.unique_integer([:positive])}"
    Application.put_env(otp_app, :ash_domains, [Domain])
    on_exit(fn -> Application.delete_env(otp_app, :ash_domains) end)

    %{opts: [otp_app: otp_app, tools: [:list_secrets]]}
  end

  test "tools/list leaves out a tool the actor may not call, and a call to it finds no such tool",
       %{opts: opts} do
    assert listed(opts, %{role: :admin}) == ["list_secrets"]
    assert listed(opts, %{role: :guest}) == []

    assert %{"error" => %{"message" => "Tool not found: list_secrets"}} =
             call(opts, %{role: :guest}, "list_secrets")
  end

  test "list_tools_for_actor?: false lists it anyway, and a call to it is refused as forbidden",
       %{opts: opts} do
    opts = Keyword.put(opts, :list_tools_for_actor?, false)

    assert listed(opts, %{role: :guest}) == ["list_secrets"]

    assert %{
             "result" => %{
               "isError" => true,
               "content" => [
                 %{"text" => "Forbidden: the current actor may not call list_secrets"}
               ]
             }
           } = call(opts, %{role: :guest}, "list_secrets")

    assert %{"error" => %{"message" => "Tool not found: list_nothing"}} =
             call(opts, %{role: :guest}, "list_nothing")
  end

  defp call(opts, actor, tool) do
    rpc(opts, actor, "tools/call", %{"name" => tool, "arguments" => %{}})
  end

  defp listed(opts, actor) do
    %{"result" => %{"tools" => tools}} = rpc(opts, actor, "tools/list", %{})
    Enum.map(tools, & &1["name"])
  end

  defp rpc(opts, actor, method, params) do
    response =
      :post
      |> conn("/", %{"jsonrpc" => "2.0", "id" => "1", "method" => method, "params" => params})
      |> Ash.PlugHelpers.set_actor(actor)
      |> Router.call(opts)

    Jason.decode!(response.resp_body)
  end
end
