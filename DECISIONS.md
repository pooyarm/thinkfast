# Decision Log — ThinkFast Dev Team Simulator

This document records technology choices, architectural decisions, and trade-offs made during the design and implementation of ThinkFast. Each decision includes the rationale and alternatives considered.

---

## D1. Language & Framework: Elixir + Phoenix LiveView

**Decision:** Build the entire application as an Elixir/Phoenix LiveView monolith.

**Rationale:**
The core problem — 7 concurrent AI agents with shared conversation state, real-time UI updates, and crash resilience — maps directly to OTP's process model:

- Each persona is a GenServer with its own state, personality parameters, and lifecycle. This is not a metaphor; GenServer *is* the agent abstraction.
- Shared conversation state is managed by an Orchestrator GenServer. Sequential `handle_call` serializes access — no race conditions, no locks, no mutex.
- LiveView provides native WebSocket connectivity. Every page is a persistent bidirectional connection. "Human interjects mid-discussion" is a `handle_event/3` — zero extra infrastructure.
- OTP supervision trees give us crash resilience. If an LLM API call crashes a persona process, the supervisor restarts it. The requirement "no crashes, hangs, or unhandled errors" is handled at the runtime level, not the application level.

**Alternatives considered:**
- **Next.js + Vercel AI SDK:** Single codebase, excellent AI SDK with built-in streaming/token tracking. Rejected because: no native WebSocket (requires custom server wrapper or SSE fallback), single-threaded event loop doesn't model concurrent agents naturally, shared state management is manual.
- **Python FastAPI + Jinja2:** Best LLM ecosystem (first-party SDKs, tiktoken). Rejected because: no Elixir/Python experience, and the concurrency/state management advantages of OTP outweigh the SDK convenience.
- **SvelteKit:** Excellent DX, minimal boilerplate. Rejected because: no significant advantage over Next.js for this use case, and WebSocket support requires adapter/plugin.

**Trade-off acknowledged:** Elixir's LLM ecosystem is immature — no first-party SDK from Anthropic or OpenAI. We accept the cost of writing a thin HTTP client wrapper in exchange for the architectural advantages listed above.

---

## D2. LLM Provider: Pluggable Adapter with Anthropic Default

**Decision:** Support multiple LLM providers through an adapter behaviour (`ThinkFast.LLM.Adapter`). Anthropic Claude is the default; OpenAI GPT is available as an alternative. Provider is selected via the `LLM_ADAPTER` environment variable.

**Rationale:**
- A pluggable adapter allows switching providers without modifying application logic — only the HTTP layer and response parsing differ.
- Model tiers (`:primary` and `:fast`) are mapped per adapter: Anthropic uses Sonnet/Haiku, OpenAI uses GPT-4o/GPT-4o-mini.
- Each adapter implements its own tool-calling format (Anthropic's `tool_use` blocks vs OpenAI's function-calling), pricing, and retry logic.
- The client module (`ThinkFast.LLM.Client`) dispatches to the configured adapter transparently.

**Models selected (Anthropic default):**
- **Claude Sonnet (claude-sonnet-4-20250514):** Used for senior personas (Sarah, Kai). These agents need deep technical analysis, nuanced code references, and sophisticated reasoning.
- **Claude Haiku (claude-haiku-4-5-20251001):** Used for all other personas and utility tasks (convergence checks, file summaries). Cheaper, faster, and the reduced capability helps model less experienced team members realistically.

**Non-obvious reasoning:** Using a weaker model for weaker personas is not just a cost optimization — it produces more realistic output. Andreas (struggling mid-level) giving Sonnet-level analysis would break immersion.

---

## D3. Context Window Strategy: Sliding Window with Recent History

**Decision:** Full conversation history for rounds 1-2. Truncated to the last 14 messages for rounds 3+.

**Rationale:**
Token usage grows with rounds if full history is always passed. With up to 7 agents speaking per round at ~500 tokens each, round 5 would carry ~17,500 tokens of history alone — before codebase context.

**Mechanism:**
- Rounds 1-2: Full conversation history is passed to each agent.
- Round 3+: Only the most recent 14 messages are included, providing enough context for continuity without excessive token cost.
- This keeps token growth bounded rather than quadratic.

---

## D4. Persona Architecture: Attribute-Driven with Compressed Identity

**Decision:** Each persona is defined by numerical behavioral parameters and a single-sentence personality description. No dynamic state mutations, no interpersonal scripting.

**Rationale:**
The challenge requires that team dynamics "emerge naturally, not be scripted." An attribute-driven system achieves this:

- Parameters like `confidence`, `disagreement_tendency`, and `activity_level` determine *whether* and *how* a persona participates — not *what* they say.
- The LLM generates content based on a structured system prompt: task → rules → compressed identity → communication style.
- Personality is kept to one sentence to prevent it from overriding the task focus.

**Key distinction:** We describe *who* the person is in one sentence. The LLM infers the behavior from the conversation context. No scripted reactions.

---

## D5. Codebase Analysis: Shared Analyzer with Tool-Calling

**Decision:** A single `Codebase.Analyzer` GenServer indexes the target repository. Personas query it dynamically through LLM tool-calling during their responses.

**Rationale:**
- Prevents redundant file reads (7 agents each scanning the same repo would be wasteful).
- Models reality: all team members have access to the same codebase, but seniors navigate it more effectively.
- Tool-calling lets personas decide *what* to look up based on the question, rather than receiving a static dump of context.

**Tools available to personas:**
- `search_files` — find files by keyword in paths
- `grep_code` — search file contents by pattern
- `read_file` — read a specific file (truncated to 4000 chars)
- `get_file_summary` — request an LLM-generated summary of a file (cached)

**Tool proficiency scaling:** The `ai_proficiency` attribute controls tool instructions in the persona's system prompt. High-proficiency personas get detailed tool guidance; low-proficiency personas get basic instructions, modeling the reality that juniors are less effective with tooling.

**Tool iteration limit:** Max 3 tool-calling rounds per persona response. If exceeded, falls back to a text-only response. Prevents infinite tool loops and bounds cost.

**Caching:** File reads and LLM-generated summaries are cached in the Analyzer's state. Repeated queries for the same file are free.

**Smart filtering:** Excludes `.git`, `node_modules`, `_build`, `deps`, `dist`, `.next`, `__pycache__`, `.elixir_ls`, `.cache`, `target`, `build`, `out`, `.svn`, `.hg`, `.DS_Store`, `coverage`, `.nyc_output`, `.pytest_cache`, `.mypy_cache`, `.tox`, `.gradle`, `.idea`, `.vscode`, and similar directories. Binary files filtered by extension. Max file size: 100KB.

---

## D6. Agent Speaking Order: Probabilistic Per-Round Selection

**Decision:** Agents don't speak in a fixed order. Each round, every persona independently decides whether to speak based on their `activity_level`, a per-round random factor, and contextual boosts.

**Rationale:**
- Fixed order feels artificial and doesn't model real team discussions.
- Not every agent needs to speak on every topic — forcing all 7 to respond every round wastes tokens and produces filler.
- The probabilistic approach means some rounds have 3 agents, others have 6. This feels realistic and keeps costs down.

**Speaking probability factors:**
- Base: `activity_level` (from persona attributes)
- Per-round random jitter: ±0.2 (fresh each round)
- First round boost: +0.2 (encourages broader participation in round 1)
- Mention boost: +0.3 (if the persona's name appeared in recent messages)
- Confidence boost: `confidence * 0.15` (round 3+)
- Disagreement boost: `disagreement_tendency * 0.15` (when >3 previous messages exist)

**Fallback:** If no speakers are selected, Sarah (highest activity) is forced to speak.

---

## D7. Discussion Convergence: LLM-Evaluated

**Decision:** Use a dedicated LLM call (fast/Haiku model) after each round to evaluate whether the discussion has reached a useful conclusion.

**Rationale:**
- An LLM call can understand whether the original question has actually been answered and whether significant disagreement remains.

**Mechanism:**
The convergence evaluator receives the round's agent messages and the original topic. It returns a JSON object:
```json
{"answered": true/false, "answer": "...", "disagreement": true/false}
```

Logic:
- `answered: true, disagreement: false` → converged (summary displayed)
- `answered: true, disagreement: true` + max rounds → max rounds reached (answer + caveat)
- `answered: false` + max rounds → max rounds reached (summary of discussion)
- Otherwise → continue to next round

**Max rounds:** 5 (hard cap to bound cost and prevent circular debates).

---

## D8. Human Interruption: Inline Injection

**Decision:** When the human sends a message during an active discussion, the message is injected into the conversation history and the current round's messages. The running discussion continues — it is not stopped or restarted.

**Implementation:** The Orchestrator's `handle_cast({:human_message, content}, %{status: :discussing})` appends the message to both `state.messages` and the current round, then broadcasts it to the LiveView. The discussion task is unaware of the injection — it picks up the message on its next `get_current_messages` call.

---

## D9. Agent Response UX: "Typing" Indicator + Complete Message

**Decision:** Show "Agent X is typing..." in the UI while the LLM call is in progress, then display the complete response when finished.

---

## D10. Prompt Structure: Priority Hierarchy

**Decision:** System prompts follow a strict priority hierarchy: Task → Rules → Identity → Behavioral Modifiers → Team Roster → Communication Style → Tool Instructions.

**Rationale:**
LLMs weight earlier content higher. By placing the task ("participate meaningfully in the team discussion") before personality, we prevent personas from prioritizing character acting over answering the question.

**Key rules (non-contradicting set):**
1. Keep responses to 2-4 sentences. No exceptions.
2. If no one has spoken yet, give your initial take.
3. If colleagues have spoken, react to their points — don't restate the same answer.
4. Back technical claims with specific file paths or code references.
5. If you have nothing new to add, say so in one sentence.
6. Do not break character.

**Evolved from:** An earlier prompt design had 11 rules with several contradictions (e.g., "keep short" vs "match your writing style", "stay focused" vs personality traits pulling toward interpersonal dynamics, "one key point" being redundant with the length rule). The rules were collapsed to 6 and conflicts were resolved by giving the task/rules layer strict precedence over personality.

**User message structure:** The discussion question appears first ("## Team discussion question"), followed by codebase context, then conversation history.

---

## D11. Discussion Collaboration: Participation Over Answering

**Decision:** Each persona's goal is to "participate meaningfully and bring their unique perspective," not to "answer the question."

**Rationale:**
When personas were told "your primary job is to answer the question," they all independently produced identical answers in round 1 — no discussion, no collaboration, instant (shallow) convergence. Shifting the goal to participation means:

- Round 1 speakers give their initial take *from their perspective*
- Subsequent speakers must react to what was said — challenge, build on, or confirm — not restate
- The discussion's goal (answering the question) is separate from the persona's goal (contributing their angle)

This produces real multi-round discussions where different perspectives surface, rather than 5 identical answers converging immediately.

---

## D12. Git URL Support: Clone and Analyze Remote Repositories

**Decision:** Accept git URLs (GitHub, GitLab, Bitbucket, etc.) in addition to local paths. Repositories are shallow-cloned to a temporary directory and cleaned up when the LiveView terminates.

**Rationale:**
- Users may want to analyze repositories they haven't cloned locally.
- Shallow clone (`--depth 1`) keeps the clone fast and minimizes disk usage.
- Auto-cleanup on LiveView termination prevents orphaned temp directories.
- The display shows the human-readable repository name (e.g., "user/repo") rather than the temp path.
