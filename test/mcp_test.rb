# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/lucida"

# MCP analytics wrapper against MCP::Tool-shaped classes (no mcp gem needed).
class McpTest < Minitest::Test
  FakeClient = Struct.new(:sent) do
    def capture(id, event, props, **kw) = sent << [id, event, props, kw]
  end

  Result = Struct.new(:err) do
    def error? = err
  end

  def tool(name, &body)
    Class.new do
      define_singleton_method(:name_value) { name }
      define_singleton_method(:call, &body)
    end
  end

  def test_tool_call_props_without_arguments
    c = FakeClient.new([])
    ok = tool("search") { |query:, server_context:| Result.new(false) && "secret #{query} #{server_context.size}" }
    bad = tool("flagged") { |server_context:| Result.new(true) }
    Lucida::MCP.instrument(c, ok, bad)
    ctx = { distinct_id: "u1", harness: "cursor", model: "opus", mcp_session_id: "s1", intent: "find docs" }
    ok.call(query: "secret arg", server_context: ctx)
    bad.call(server_context: ctx)
    id, event, props, kw = c.sent[0]
    assert_equal ["u1", "$mcp_tool_call", { process_person_profile: true }], [id, event, kw]
    assert_equal({ "tool" => "search", "ok" => true, "intent" => "find docs", "harness" => "cursor",
                   "model" => "opus", "mcp_session_id" => "s1" }, props)
    refute c.sent[1][2]["ok"]
    refute_includes c.sent.inspect, "secret"
  end

  def test_raise_is_not_ok_and_reraised
    c = FakeClient.new([])
    boom = tool("boom") { |server_context:| raise ArgumentError, "leak" }
    Lucida::MCP.instrument(c, boom)
    assert_raises(ArgumentError) { boom.call(server_context: {}) }
    id, _, props, kw = c.sent[0]
    assert_nil id
    assert_equal({ process_person_profile: false }, kw)
    refute props["ok"]
  end
end
