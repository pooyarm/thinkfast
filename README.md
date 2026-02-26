# ThinkFast — Dev Team Simulator

ThinkFast is an interactive multi-agent system that models a 7-person engineering team as AI-powered personas. Point it at any local repository or git URL, ask a question, and watch the team discuss, debate, and converge on technical assessments — grounded in the actual codebase.

Built with Elixir, Phoenix LiveView, and Claude/GPT via a pluggable LLM adapter.

## Prerequisites

- Elixir 1.17+ / Erlang OTP 26+
- An [Anthropic API key](https://console.anthropic.com/) or [OpenAI API key](https://platform.openai.com/)
- Git (for cloning remote repositories)

## Setup

```bash
# Install dependencies
mix deps.get

# Configure your API key
cp .env.example .env
# Edit .env and set ANTHROPIC_API_KEY (or OPENAI_API_KEY with LLM_ADAPTER=openai)

# Start the server
mix phx.server
```

Open [http://localhost:4000](http://localhost:4000) in your browser.

Add `?debug` to the URL (`http://localhost:4000/?debug`) to see tool-calling activity (file searches, reads) in the chat.

## Usage

1. Enter a local repository path (`/path/to/project`) or a git URL (`https://github.com/user/repo`)
2. Wait for the codebase analysis to complete (file tree, tech stack, architecture overview)
3. Ask the team a question — e.g. "What are the main modules and how do they fit together?"
4. Watch the personas discuss: typing indicators, colored messages, role badges
5. Send a follow-up message at any time — it's injected into the ongoing discussion so the next persona to speak can react to it naturally
6. The cost counter in the header tracks token usage and dollar cost in real time

## The Team

| Name | Role | Model | Personality |
|------|------|-------|-------------|
| Sarah | Senior Developer | Sonnet / GPT-4o | High-standards perfectionist who demands thoroughness and code quality |
| Kai | Senior Developer | Sonnet / GPT-4o | Pragmatic deep-worker who delivers reliably but avoids team dynamics |
| Tom | Senior Developer | Haiku / GPT-4o-mini | Long-tenured but disengaged; gives plausible but shallow answers |
| Lara | Mid-Level Developer | Haiku / GPT-4o-mini | Enthusiastic mid-level growing fast; sometimes overreaches |
| Jonas | Mid-Level Developer | Haiku / GPT-4o-mini | Cautious and risk-aware; identifies real risks but over-cautions |
| Andreas | Mid-Level Developer | Haiku / GPT-4o-mini | Friendly and eager but underperforming; misses context |
| Nina | Junior Developer | Haiku / GPT-4o-mini | Talented junior with growing self-doubt; hedges unnecessarily |

Each persona has numeric attributes (confidence, activity level, disagreement tendency, collaboration, AI proficiency) that influence their participation probability, codebase tool usage, and interaction dynamics.

## Architecture

```
Application Supervisor
├── Phoenix.PubSub (Thinkfast.PubSub)
├── Discussion.Supervisor (GenServer)
│   └── DynamicSupervisor (per session)
│       ├── Codebase.Analyzer — indexes repo, answers tool queries
│       ├── Cost.Tracker — accumulates token usage and cost
│       ├── Persona (×7) — GenServer per team member
│       └── Discussion.Orchestrator — runs multi-round discussion loop
└── ThinkfastWeb.Endpoint (Phoenix/LiveView)
```

**Communication:** The Orchestrator broadcasts events via Phoenix PubSub on a session-specific topic (`discussion:{session_id}`). The LiveView subscribes and renders messages, typing indicators, and cost updates in real time.

**Discussion loop:** The Orchestrator spawns a background process that runs discussion rounds. Each round: select speakers probabilistically → each persona responds sequentially (with tool-calling against the Analyzer) → check for LLM-evaluated convergence → loop or finish.

**Human interruption:** When the human sends a message mid-discussion, it's injected into the conversation history and the current round. The discussion continues — the next persona to speak sees the message and can react to it naturally.

**Tool-calling:** Personas can search for files, grep code, read files, and request LLM-generated file summaries from the Analyzer. Tool usage depth varies by `ai_proficiency` — seniors use tools effectively, juniors less so.

## Key Files

| Path | Purpose |
|------|---------|
| `lib/thinkfast/persona/attributes.ex` | All 7 persona definitions |
| `lib/thinkfast/persona/persona.ex` | Persona GenServer with tool-calling loop |
| `lib/thinkfast/persona/prompt_builder.ex` | System/user prompt construction (priority hierarchy) |
| `lib/thinkfast/codebase/analyzer.ex` | Repo indexing, file search, grep, summaries |
| `lib/thinkfast/codebase/git_cloner.ex` | Git URL cloning with auto-cleanup |
| `lib/thinkfast/discussion/orchestrator.ex` | Multi-round discussion coordination |
| `lib/thinkfast/discussion/speaker_selector.ex` | Probabilistic speaker selection |
| `lib/thinkfast/discussion/convergence.ex` | LLM-based convergence detection |
| `lib/thinkfast/discussion/supervisor.ex` | Session lifecycle management |
| `lib/thinkfast/llm/client.ex` | LLM client dispatcher |
| `lib/thinkfast/llm/adapter.ex` | LLM adapter behaviour |
| `lib/thinkfast/llm/adapters/anthropic.ex` | Claude adapter |
| `lib/thinkfast/llm/adapters/openai.ex` | GPT adapter |
| `lib/thinkfast/llm/tools.ex` | Tool definitions and execution |
| `lib/thinkfast/cost/tracker.ex` | Token/cost accumulator |
| `lib/thinkfast_web/live/chat_live.ex` | Chat UI (LiveView) |

## Design Decisions

See [DECISIONS.md](DECISIONS.md) for a detailed log of technology choices, architectural decisions, and trade-offs.
