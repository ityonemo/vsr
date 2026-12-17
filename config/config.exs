import Config

# The formal-verification build (`MIX_ENV=lynx mix test`) translates the
# compiled code to Lean. Lynx models the Erlang runtime, but not the
# `:telemetry` handler table nor the logger, so instrumentation is compiled
# out (CONFORMANCE.md §0.2, "Instrumentation"). Every other environment keeps
# the defaults.
if config_env() == :lynx do
  config :vsr, telemetry: false

  config :logger,
    compile_time_purge_matching: [
      [application: :vsr]
    ]
end
