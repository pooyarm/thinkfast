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

**Trade-off acknowledged:** Elixir's LLM ecosystem is immature — no first-party SDK from Anthropic or OpenAI. We accept the cost of writing a thin HTTP client wrapper (~50-80 lines) in exchange for the architectural advantages listed above.

---

## D2. LLM Provider: Anthropic Claude (Exclusive)

**Decision:** Use Anthropic Claude exclusively. No OpenAI.

**Rationale:**
- Simplifies the LLM client to a single API integration (one auth scheme, one response format, one error handling path).
- Claude excels at persona consistency in long system prompts — critical when each agent must maintain distinct personality traits across multiple discussion rounds.
- Reduces configuration surface: one API key, one provider to document in README.

**Models selected:**
- **Claude Sonnet (claude-sonnet-4-20250514):** Used for senior personas (Sarah, Kai). These agents need deep technical analysis, nuanced code references, and sophisticated reasoning.
- **Claude Haiku (claude-haiku-4-20250514):** Used for all other personas (Tom, Lara, Jonas, Andreas, Nina). Cheaper, faster, and the reduced capability actually *helps* model less experienced or disengaged team members realistically.

**Non-obvious reasoning:** Using a weaker model for weaker personas is not just a cost optimization — it produces more realistic output. Andreas (struggling junior) giving GPT-4-level analysis would break immersion. Haiku's occasional shallowness and simpler reasoning mirrors the persona traits we want to model.

**Cost estimate:** ~$0.02-0.04 per discussion round (assuming ~5 agents speak, ~2K input / ~500 output tokens each). A full 5-round discussion costs approximately $0.10-0.20. Economically viable for real use.

---

## D3. Context Window Strategy: Sliding Window + Round Summarization

**Decision:** Full conversation history for rounds 1-2. Summarized history for rounds 3+.

**Rationale:**
Token usage grows quadratically with rounds if full history is always passed. With 7 agents potentially speaking per round at ~500 tokens each, round 5 would carry ~17,500 tokens of history alone — before codebase context.

**Mechanism:**
- Rounds 1-2: Full conversation history is passed to each agent.
- Round 3+: A cheap Haiku call summarizes rounds 1 through N-2 into a concise "discussion so far" paragraph. Only the summary + the last full round + codebase context go into the prompt.
- This keeps token growth linear rather than quadratic.

**Alternatives considered:**
- Simple truncation (drop old messages): Too lossy — agents repeat themselves, lose thread.
- RAG on conversation history: Overengineered for 3-5 rounds of discussion.
- Always full history: Works for 2-3 rounds but becomes expensive and hits context limits at 5+.

---

## D4. Persona Architecture: Attribute-Driven, Not Script-Driven

**Decision:** Each persona is defined by a set of numerical behavioral parameters that feed into probabilistic decisions and prompt construction. No hardcoded behavioral scripts.

**Rationale:**
The challenge explicitly requires that team dynamics "emerge naturally, not be scripted." An attribute-driven system achieves this:

- Parameters like `confidence`, `disagreement_tendency`, and `activity_level` determine *whether* and *how* a persona participates — not *what* they say.
- The LLM generates the actual content based on the persona's system prompt (personality, writing style, strengths/weaknesses) combined with the conversation context.
- Emergent dynamics arise because parameter interactions create realistic situations: Nina's low confidence + Tom's high mistake rate naturally produces the "Nina loses confidence from Tom's bad reviews" dynamic without any explicit coupling.

**Key distinction:** We describe *situations* to agents ("Tom just gave a surface-level answer"), never *reactions* ("You should feel less confident now"). The persona definition drives the reaction.

---

## D5. Codebase Analysis: Shared Analyzer with Per-Persona Query Proficiency

**Decision:** A single `CodebaseAnalyzer` GenServer indexes the target repository once. Personas query it with varying sophistication based on their `ai_proficiency` attribute.

**Rationale:**
- Prevents redundant file reads (7 agents each scanning the same repo would be wasteful).
- Models reality: all team members have access to the same codebase, but seniors navigate it more effectively than juniors.
- The analyzer caches file reads and LLM-generated summaries, so repeated queries for the same file are free.

**Analysis depth:** "File tree + manifest summary as base context, with on-demand file reads." Initial indexing is shallow (file tree, dependency manifests, key file detection). Deeper analysis happens on demand when personas request specific files or modules.

**Smart filtering:** Excludes `.git`, `node_modules`, `_build`, `deps`, `vendor`, `dist`, `.next`, `__pycache__`, and similar directories during initial scan.

---

## D6. Agent Speaking Order: Probabilistic, Not Fixed

**Decision:** Agents don't speak in a fixed order. Each round, every persona independently decides whether to speak based on their `activity_level`, `mood` (randomized per session), and topic relevance.

**Rationale:**
- Fixed order feels artificial and doesn't model real team discussions.
- Not every agent needs to speak on every topic — forcing all 7 to respond every round wastes tokens and produces filler.
- The probabilistic approach means some rounds have 3 agents, others have 6. This feels realistic and keeps costs down.

---

## D7. Discussion Convergence: Dynamic with Max Cap

**Decision:** Multiple discussion rounds continue until a persona makes a confident decision proposal and sufficient agreement is reached, or a maximum round cap (5) is hit.

**Rationale:**
- Single-round discussions can't produce convergence — the challenge requires "discussions converge toward a consolidated outcome."
- Unlimited rounds risk runaway costs and circular debates.
- The convergence check looks for: (a) a decision proposal from any agent, (b) agreement ratio above threshold (e.g., agreements >= speakers - 2), (c) no more than 2 active disagreements.
- If max rounds are reached without convergence, all unresolved points of disagreement are explicitly surfaced.

---

## D8. Human Interruption: Immediate Injection

**Decision:** When the human sends a message during an active discussion round, it is immediately added to the conversation history. Remaining agents in the current round see it in their context and respond to it naturally.

**Rationale:**
- Queuing until next round makes the human feel ignored.
- Restarting the round wastes already-generated responses.
- Immediate injection is the most natural model — it's how real meetings work when the manager speaks up mid-discussion.

**Implementation:** The Orchestrator GenServer receives `:human_message`, appends it to conversation state, and the next persona in the round receives the updated history.

---

## D9. Agent Response UX: "Typing" Indicator + Complete Message

**Decision:** Show "Agent X is typing..." in the UI while the LLM call is in progress, then display the complete response when finished.

**Rationale:**
- The challenge explicitly says "full token streaming is not required."
- A typing indicator provides adequate UX feedback without the complexity of parsing SSE streams from the Anthropic API.
- Simplifies the LLM client significantly — just a single HTTP POST with JSON response.
- If time permits, streaming can be added later as a progressive enhancement.

---

## D10. Making Agents Reference Each Other: System Prompt Instruction

**Decision:** Use system prompt instructions to enforce referencing behavior. Each persona's system prompt includes explicit instructions to reference colleagues by name, agree/disagree/build on prior statements.

**Rationale:**
- Simplest approach that reliably works.
- The conversation history is passed with each message labeled by author name, making it natural for the LLM to reference specific people and their statements.
- Combined with the persona's personality definition (e.g., Sarah challenges shallow analysis, Jonas pushes back on aggressive timelines), the referencing naturally produces realistic interactions.

**Alternative considered:**
- Dynamic context injection ("Tom just gave a surface-level answer — consider how this affects you"): More powerful for emergent dynamics but adds complexity. Can be added as a refinement if basic prompt instruction isn't producing enough interaction depth.
