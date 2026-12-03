const { onRequest } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const admin = require("firebase-admin");

admin.initializeApp();

const deepSeekApiKey = defineSecret("DEEPSEEK_API_KEY");
const ALLOWED_MODELS = new Set(["deepseek-flash", "deepseek-v4-pro"]);

/**
 * Authenticated HTTPS proxy to DeepSeek Chat Completions API.
 * Keeps DEEPSEEK_API_KEY server-side in Firebase Secret Manager.
 *
 * Setup:
 *   firebase functions:secrets:set DEEPSEEK_API_KEY
 *   firebase deploy --only functions
 *
 * Then build Flutter web with:
 *   flutter build web --dart-define=DEEPSEEK_PROXY_URL=<deployed-function-url>
 */
exports.deepSeekInterpret = onRequest(
  {
    region: "asia-southeast1",
    cors: true,
    secrets: [deepSeekApiKey],
    timeoutSeconds: 60,
    memory: "256MiB",
  },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ error: { message: "Method not allowed" } });
      return;
    }

    const authHeader = req.headers.authorization || "";
    if (authHeader.startsWith("Bearer ")) {
      const idToken = authHeader.slice("Bearer ".length).trim();
      if (idToken) {
        try {
          await admin.auth().verifyIdToken(idToken);
        } catch {
          res.status(401).json({ error: { message: "Invalid Firebase Auth token" } });
          return;
        }
      }
    }

    const body = req.body && typeof req.body === "object" ? req.body : {};
    const model = ALLOWED_MODELS.has(body.model) ? body.model : "deepseek-flash";
    if (!Array.isArray(body.messages) || body.messages.length === 0) {
      res.status(400).json({ error: { message: "Missing messages payload" } });
      return;
    }

    try {
      const upstream = await fetch("https://api.deepseek.com/chat/completions", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${deepSeekApiKey.value()}`,
        },
        body: JSON.stringify({
          model,
          messages: body.messages,
          temperature: typeof body.temperature === "number" ? body.temperature : 0.3,
          max_tokens:
            typeof body.max_tokens === "number"
              ? Math.min(body.max_tokens, 2000)
              : 1500,
          response_format: body.response_format || { type: "json_object" },
        }),
      });

      const text = await upstream.text();
      res.status(upstream.status).type("application/json").send(text);
    } catch (err) {
      res.status(502).json({
        error: { message: `Upstream DeepSeek request failed: ${err.message}` },
      });
    }
  }
);
