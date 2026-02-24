alias ThinkFast.Persona
alias ThinkFast.Persona.Attributes

fake_codebase = """
This is a Phoenix LiveView project with the following structure:

lib/
  myapp/
    accounts/
      user.ex          - User schema with email, hashed_password, role fields
      auth.ex          - Authentication logic using bcrypt, session-based auth
    catalog/
      product.ex       - Product schema with name, price, stock_count
      product_search.ex - Full-text search using PostgreSQL tsvector
    orders/
      order.ex         - Order schema with user_id, status, total
      checkout.ex      - Checkout flow, no payment integration yet
  myapp_web/
    live/
      product_live/
        index.ex       - Lists products with LiveView, has sorting + filtering
        show.ex        - Product detail page
      cart_live.ex     - Shopping cart using LiveView assigns (not persisted)
    router.ex          - Standard Phoenix router with auth plugs

Dependencies: Phoenix 1.7, LiveView 0.20, Ecto 3.11, bcrypt_elixir
No test files exist. No CI/CD configuration found.
"""

fake_history = """
[Human]: We need to plan the migration from session-based auth to JWT tokens. \
What are the key considerations and how should we approach this?
"""

topic = "Migration from session-based auth to JWT tokens"

IO.puts("=== ThinkFast Persona Validation ===\n")

# --- Test Sarah ---
IO.puts("--- Sarah (Senior Developer, Sonnet) ---\n")
sarah_attrs = Attributes.get("Sarah")
{:ok, sarah_pid} = Persona.start_link(sarah_attrs)

case Persona.respond(sarah_pid, fake_history, fake_codebase, topic) do
  {:ok, %{content: content, usage: usage}} ->
    IO.puts(content)
    IO.puts("\n  [Tokens: #{usage.input_tokens} in / #{usage.output_tokens} out]\n")

  {:error, reason} ->
    IO.puts("  ERROR: #{inspect(reason)}\n")
end

# --- Test Tom ---
IO.puts("--- Tom (Senior Developer, Haiku) ---\n")
tom_attrs = Attributes.get("Tom")
{:ok, tom_pid} = Persona.start_link(tom_attrs)

tom_history = """
[Human]: We need to plan the migration from session-based auth to JWT tokens. \
What are the key considerations and how should we approach this?

[Sarah]: Looking at lib/myapp/accounts/auth.ex, the current session-based authentication \
is tightly coupled to Phoenix's session management. Moving to JWT would require us to \
rethink several layers. First, we need to consider token storage — are we going stateless \
with short-lived access tokens and refresh tokens, or hybrid? The checkout.ex flow currently \
relies on session state, which complicates things. I propose we start with a detailed audit \
of every session dependency across the codebase before writing any migration code.
"""

case Persona.respond(tom_pid, tom_history, fake_codebase, topic) do
  {:ok, %{content: content, usage: usage}} ->
    IO.puts(content)
    IO.puts("\n  [Tokens: #{usage.input_tokens} in / #{usage.output_tokens} out]\n")

  {:error, reason} ->
    IO.puts("  ERROR: #{inspect(reason)}\n")
end

# --- Test dynamic state ---
IO.puts("--- Dynamic state tests ---\n")

state = Persona.get_state(sarah_pid)
IO.puts("Sarah initial confidence: #{state.confidence}")
IO.puts("Sarah mood: #{state.mood}\n")

GenServer.stop(sarah_pid)
GenServer.stop(tom_pid)

IO.puts("=== Validation complete ===")
