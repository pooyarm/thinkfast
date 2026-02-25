# ThinkFast — Dev Team Simulator

ThinkFast is an interactive multi-agent system that models a 7-person engineering team as AI-powered personas. Point it at any local code repository, ask a question, and watch the team discuss, debate, and converge on technical assessments — grounded in the actual codebase.

Built with Elixir, Phoenix LiveView, and Anthropic Claude.

## Prerequisites

- Elixir 1.17+ / Erlang OTP 26+
- An [Anthropic API key](https://console.anthropic.com/)

## Setup

```bash
# Install dependencies
mix deps.get

# Configure your API key
cp .env.example .env
# Edit .env and add your Anthropic API key

# Start the server
mix phx.server
```

Open [http://localhost:4000](http://localhost:4000) in your browser.

## Usage

1. Enter the absolute path to any local repository
2. Wait for the codebase analysis to complete (file tree, tech stack, architecture overview)
3. Ask the team a question — e.g. "What are the main modules and how do they fit together?"
4. Watch the personas discuss: typing indicators, colored messages, role badges
5. Send follow-up messages at any time to steer the conversation (even mid-round)
6. The cost counter in the header tracks token usage and dollar cost in real time

## The Team

| Name | Role | Model | Personality |
|------|------|-------|-------------|
| Sarah | Senior Developer | Claude Sonnet | Direct, opinionated, high confidence |
| Kai | Senior Developer | Claude Sonnet | Thoughtful architect, measured |
| Tom | Senior Developer | Claude Haiku | Blunt, skeptical, challenges everything |
| Lara | Mid-Level Developer | Claude Haiku | Collaborative, asks good questions |
| Jonas | Mid-Level Developer | Claude Haiku | Pragmatic, focused on delivery |
| Andreas | Mid-Level Developer | Claude Haiku | Enthusiastic, sometimes unfocused |
| Nina | Junior Developer | Claude Haiku | Careful, detail-oriented, less confident |

Each persona has numeric attributes (confidence, activity level, disagreement tendency, decision-making ability, etc.) that influence their participation probability, speaking style, and interaction dynamics.

## Architecture

```
Application Supervisor
├── Phoenix.PubSub (Thinkfast.PubSub)
├── Discussion.Supervisor (GenServer)
│   └── DynamicSupervisor (per session)
│       ├── Codebase.Analyzer — indexes repo, generates overview
│       ├── Cost.Tracker — accumulates token usage and cost
│       ├── Persona (x7) — GenServer per team member
│       └── Discussion.Orchestrator — runs multi-round discussion loop
└── ThinkfastWeb.Endpoint (Phoenix/LiveView)
```

**Communication flow:** The Orchestrator broadcasts events via Phoenix PubSub on a session-specific topic (`discussion:{session_id}`). The LiveView subscribes to this topic and renders messages, typing indicators, and cost updates in real time.

**Discussion loop:** The Orchestrator spawns a background Task that runs the discussion rounds. Each round: select speakers probabilistically, call each persona's LLM sequentially, check for convergence, then loop or finish. Human messages are injected into the conversation state immediately and picked up by the next persona.

## Key Files

| Path | Purpose |
|------|---------|
| `lib/thinkfast/persona/attributes.ex` | All 7 persona definitions |
| `lib/thinkfast/persona/persona.ex` | Persona GenServer (LLM calls) |
| `lib/thinkfast/persona/prompt_builder.ex` | System/user prompt construction |
| `lib/thinkfast/codebase/analyzer.ex` | Repo indexing and overview |
| `lib/thinkfast/discussion/orchestrator.ex` | Multi-round discussion coordination |
| `lib/thinkfast/discussion/speaker_selector.ex` | Probabilistic speaker selection |
| `lib/thinkfast/discussion/convergence.ex` | Decision convergence detection |
| `lib/thinkfast/discussion/supervisor.ex` | Session lifecycle management |
| `lib/thinkfast/llm/client.ex` | Anthropic API client with retries |
| `lib/thinkfast/cost/tracker.ex` | Token/cost accumulator |
| `lib/thinkfast_web/live/chat_live.ex` | Chat UI (LiveView) |

## Design Decisions

See [DECISIONS.md](DECISIONS.md) for a detailed log of technology choices, architectural decisions, and trade-offs.
