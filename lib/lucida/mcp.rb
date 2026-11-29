# frozen_string_literal: true

module Lucida
  # MCP analytics (LC-AI-127): product analytics for your own MCP server on the official `mcp` gem.
  # Each instrumented tool call emits `$mcp_tool_call` with the tool, a boolean `ok`, the harness, model,
  # MCP session id and intent when the info resolver knows them. Arguments, results and error details are
  # never captured; latency and error rates belong in Watchtower. The gem is duck-typed, not required.
  module MCP
    TOOL_CALL = "$mcp_tool_call"
    FEEDBACK = "$mcp_feedback"
    FEEDBACK_TOOL = "send_feedback"
    FEEDBACK_DESCRIPTION = "Tell the server's developers about a capability you needed but this server does not have."
    MAX_TEXT = 500
    INFO_KEYS = %i[harness harness_version model mcp_session_id].freeze

    module_function

    # Default info: the keys of the server_context hash (distinct_id, harness, harness_version, model,
    # mcp_session_id, intent).
    def default_info(server_context) = server_context.is_a?(Hash) ? server_context : {}

    def text(value) = value.is_a?(String) && !value.empty? ? value[0, MAX_TEXT] : nil

    def emit(client, info, event, props)
      INFO_KEYS.each { |k| (v = text(info[k] || info[k.to_s])) && props[k.to_s] = v }
      id = text(info[:distinct_id] || info["distinct_id"]) || props["mcp_session_id"]
      client.capture(id, event, props, process_person_profile: !id.nil?)
    rescue StandardError
      nil # analytics never breaks a tool call
    end

    def tool_call(client, tool, ok, info)
      props = { "tool" => tool, "ok" => ok }
      (intent = text(info[:intent] || info["intent"])) && props["intent"] = intent
      emit(client, info, TOOL_CALL, props)
    end

    def error_result?(res) = res.respond_to?(:error?) ? res.error? : false

    # Instruments MCP::Tool subclasses in place: `Lucida::MCP.instrument(lucida, SearchTool, info: ->(ctx) { ... })`.
    def instrument(client, *tools, info: method(:default_info))
      tools.each do |tool|
        name = tool.respond_to?(:name_value) ? tool.name_value : tool.name.to_s
        tool.singleton_class.prepend(Module.new do
          define_method(:call) do |*args, server_context: nil, **kwargs|
            res = super(*args, server_context: server_context, **kwargs)
            MCP.tool_call(client, name, !MCP.error_result?(res), info.call(server_context) || {})
            res
          rescue StandardError
            MCP.tool_call(client, name, false, info.call(server_context) || {})
            raise
          end
        end)
      end
      tools
    end

    # The virtual send_feedback tool (the collectFeedback option): add the returned class to the server's tools.
    def feedback_tool(client, info: method(:default_info))
      ::Class.new(::MCP::Tool) do
        tool_name FEEDBACK_TOOL
        description FEEDBACK_DESCRIPTION
        input_schema(properties: { missing_capability: { type: "string" }, text: { type: "string" } },
                     required: ["missing_capability"])
        define_singleton_method(:call) do |missing_capability: nil, text: nil, server_context: nil|
          props = { "missing_capability" => MCP.text(missing_capability), "text" => MCP.text(text) }.compact
          MCP.emit(client, info.call(server_context) || {}, FEEDBACK, props)
          ::MCP::Tool::Response.new([{ type: "text", text: "Thanks, the feedback was recorded." }])
        end
      end
    end
  end
end
