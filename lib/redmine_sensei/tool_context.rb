# frozen_string_literal: true

module RedmineSensei
  # What a tool is allowed to know: the issue under analysis, the identity the
  # results must be filtered by, the rule, and the run the invocations belong to.
  # Deliberately not the controller or the request.
  ToolContext = Struct.new(:issue, :identity, :rule, :run, keyword_init: true)
end
