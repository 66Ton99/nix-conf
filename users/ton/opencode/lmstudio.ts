// Dynamic LM Studio models for OpenCode.
//
// OpenCode calls the `provider.models` hook whenever it builds the provider
// list (on every start). We replace the static models.dev list for the
// built-in `lmstudio` provider with whatever LM Studio actually has
// downloaded right now. Per-model overrides in opencode.jsonc
// (provider.lmstudio.models.<id>) are still applied on top.
//
// Base URL: provider.lmstudio.options.baseURL in config, else env
// LMSTUDIO_BASE_URL, else http://127.0.0.1:1234/v1.
import type { Plugin } from "@opencode-ai/plugin"

const PROVIDER_ID = "lmstudio"
const DEFAULT_BASE = "http://127.0.0.1:1234/v1"
const MAX_OUTPUT = 32768
const TIMEOUT_MS = 2500

type V1Model = {
  type: "llm" | "vlm" | "embedding" | "embeddings" | string
  key: string
  display_name?: string
  quantization?: { name?: string }
  loaded_instances?: Array<{ config?: { context_length?: number } }>
  max_context_length?: number
  capabilities?: {
    vision?: boolean
    trained_for_tool_use?: boolean
    reasoning?: unknown
  }
}

type V0Model = {
  id: string
  type: string
  quantization?: string
  state?: string
  max_context_length?: number
  loaded_context_length?: number
  capabilities?: string[]
}

type Normalized = {
  id: string
  name: string
  vision: boolean
  tools: boolean
  reasoning: boolean
  context: number
}

async function getJson(url: string): Promise<any> {
  const res = await fetch(url, { signal: AbortSignal.timeout(TIMEOUT_MS) })
  if (!res.ok) throw new Error(`${url} -> HTTP ${res.status}`)
  return res.json()
}

// The native REST API lives next to /v1, e.g. http://host:1234/api/v1/models.
function apiRoot(baseURL: string) {
  return baseURL.replace(/\/+$/, "").replace(/\/v1$/, "")
}

const REASONING_HINT = /gpt-oss|qwen3|deepseek-r1|qwq|magistral|phi-4-reasoning|thinking/i

async function listModels(baseURL: string): Promise<Normalized[]> {
  const root = apiRoot(baseURL)
  try {
    const { models } = (await getJson(`${root}/api/v1/models`)) as { models: V1Model[] }
    return models
      .filter((m) => m.type === "llm" || m.type === "vlm")
      .map((m) => {
        const loaded = m.loaded_instances?.[0]?.config?.context_length
        const quant = m.quantization?.name
        return {
          id: m.key,
          name: [m.display_name ?? m.key, quant].filter(Boolean).join(" · "),
          vision: Boolean(m.capabilities?.vision),
          tools: Boolean(m.capabilities?.trained_for_tool_use),
          reasoning: Boolean(m.capabilities?.reasoning) || REASONING_HINT.test(m.key),
          context: loaded ?? m.max_context_length ?? 32768,
        }
      })
  } catch {
    // Older LM Studio: fall back to the v0 REST API, then plain OpenAI list.
  }
  try {
    const { data } = (await getJson(`${root}/api/v0/models`)) as { data: V0Model[] }
    return data
      .filter((m) => m.type === "llm" || m.type === "vlm")
      .map((m) => ({
        id: m.id,
        name: [m.id, m.quantization].filter(Boolean).join(" · "),
        vision: m.type === "vlm",
        tools: m.capabilities?.includes("tool_use") ?? true,
        reasoning: REASONING_HINT.test(m.id),
        context: m.loaded_context_length ?? m.max_context_length ?? 32768,
      }))
  } catch {}
  const { data } = (await getJson(`${baseURL.replace(/\/+$/, "")}/models`)) as { data: { id: string }[] }
  return data
    .filter((m) => !/embed/i.test(m.id))
    .map((m) => ({
      id: m.id,
      name: m.id,
      vision: false,
      tools: true,
      reasoning: REASONING_HINT.test(m.id),
      context: 32768,
    }))
}

export const LMStudioModels: Plugin = async () => ({
  provider: {
    id: PROVIDER_ID,
    async models(provider) {
      const configured = provider.options?.baseURL
      const baseURL = (typeof configured === "string" && configured) || process.env.LMSTUDIO_BASE_URL || DEFAULT_BASE

      let found: Normalized[]
      try {
        found = await listModels(baseURL)
      } catch {
        // LM Studio is not running: show no models rather than stale ones.
        return {}
      }

      return Object.fromEntries(
        found.map((m) => [
          m.id,
          {
            id: m.id,
            providerID: PROVIDER_ID,
            api: { id: m.id, url: baseURL, npm: "@ai-sdk/openai-compatible" },
            name: m.name,
            capabilities: {
              temperature: true,
              reasoning: m.reasoning,
              attachment: m.vision,
              toolcall: m.tools,
              input: { text: true, audio: false, image: m.vision, video: false, pdf: false },
              output: { text: true, audio: false, image: false, video: false, pdf: false },
              interleaved: false,
            },
            cost: { input: 0, output: 0, cache: { read: 0, write: 0 } },
            limit: { context: m.context, output: Math.min(MAX_OUTPUT, m.context) },
            status: "active",
            options: {},
            headers: {},
            release_date: "",
          },
        ]),
      )
    },
  },
})
