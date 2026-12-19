import Config

config :clay, token_signing_secret: "KRKikw22sa09izjopBtu6KwCi8nWnoZ4"
config :bcrypt_elixir, log_rounds: 1

config :ash,
  policies: [show_policy_breakdowns?: true],
  keyset_signing_secret: "b52NEGnRdyrT/sYNPbp+52KYnlJ1jwxoMcboyEDzjCk",
  disable_async?: true

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :clay, Clay.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "clay_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :clay, ClayWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "7Uz4qW6g1+nkRtSeWJ/r5KJI+XOsnJW9ZwS7/NYRMkwQ324EiW8iqDYCqS3+cqUf",
  server: false

config :clay, Clay.Vault,
  ciphers: [
    default:
      {Cloak.Ciphers.AES.GCM,
       tag: "AES.GCM.V1",
       key: Base.decode64!("fS2omrT2wTc8FRM3terKg5biaefDLmws9OkXKY0waN8="),
       iv_length: 12}
  ]

# In test we don't send emails
config :clay, Clay.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :clay, Oban, testing: :manual

config :phoenix_test, :endpoint, ClayWeb.Endpoint
