import { defineSecret } from "firebase-functions/params";
import { HttpsError, onCall } from "firebase-functions/v2/https";
import { z } from "zod";
import { REGION } from "../utils/firebase";

/**
 * OPTIONAL AI support assistant behind a provider abstraction. The app works without it: when no key
 * is configured the function returns `unavailable` and the client hides the feature.
 * Privacy: only the user's free-text question is sent — never locations, messages or payment data.
 */
const AI_PROVIDER = defineSecret("AI_PROVIDER"); // "anthropic" | "openai" | "gemini"
const AI_API_KEY = defineSecret("AI_API_KEY");

interface AIProvider { complete(system: string, user: string): Promise<string> }

class AnthropicProvider implements AIProvider {
  constructor(private key: string) {}
  async complete(system: string, user: string) {
    const r = await fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: { "x-api-key": this.key, "anthropic-version": "2023-06-01", "content-type": "application/json" },
      body: JSON.stringify({ model: "claude-haiku-5-5", max_tokens: 400, system, messages: [{ role: "user", content: user }] }),
    });
    if (!r.ok) throw new Error(`AI provider error ${r.status}`);
    const j = (await r.json()) as { content: { type: string; text?: string }[] };
    return j.content.find((c) => c.type === "text")?.text ?? "";
  }
}

class OpenAIProvider implements AIProvider {
  constructor(private key: string) {}
  async complete(system: string, user: string) {
    const r = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: { authorization: `Bearer ${this.key}`, "content-type": "application/json" },
      body: JSON.stringify({ model: "gpt-4o-mini", max_tokens: 400, messages: [{ role: "system", content: system }, { role: "user", content: user }] }),
    });
    if (!r.ok) throw new Error(`AI provider error ${r.status}`);
    const j = (await r.json()) as { choices: { message: { content: string } }[] };
    return j.choices[0]?.message.content ?? "";
  }
}

function provider(): AIProvider | null {
  const key = AI_API_KEY.value();
  if (!key) return null;
  return AI_PROVIDER.value() === "openai" ? new OpenAIProvider(key) : new AnthropicProvider(key);
}

const SYSTEM = "You are RideSync's support assistant for a ride-hailing app in India. Be brief and practical. " +
  "Never claim to contact emergency services; for emergencies tell the user to call 112. Do not request personal or payment details.";

export const aiSupportAssistant = onCall({ region: REGION, secrets: [AI_PROVIDER, AI_API_KEY] }, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in required");
  const { question } = z.object({ question: z.string().trim().min(3).max(500) }).strict().parse(request.data);
  const p = provider();
  if (!p) return { available: false, answer: null };
  return { available: true, answer: await p.complete(SYSTEM, question) };
});
