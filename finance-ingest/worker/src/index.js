// Cloudflare Email Worker for finance-ingest.
//
// It streams each message, byte for byte, to the receiver on osiris over mTLS
// and turns the answer into the SMTP result. It never parses, stores or logs
// the message, so the receiver can verify the original DKIM signatures.
//
// - 2xx: accepted.
// - 403, 413, 422: rejected with a permanent 5xx; the sender gets a bounce.
// - Anything else: the handler throws, Cloudflare answers with a temporary 4xx
//   and the sender (Proton) retries later.

const MAX_BYTES = 10 * 1024 * 1024;
const PERMANENT = new Set([403, 413, 422]);

export default {
  async email(message, env) {
    // One-time activation: hand Proton's forwarding invitation to its owner.
    if (env.SETUP_FORWARD_TO) {
      await message.forward(env.SETUP_FORWARD_TO);
      return;
    }

    if (message.rawSize > MAX_BYTES) {
      message.setReject("Message too large");
      return;
    }

    const { readable, writable } = new FixedLengthStream(message.rawSize);
    const [response] = await Promise.all([
      env.INGEST.fetch(env.INGEST_URL, {
        method: "POST",
        headers: { "Content-Type": "message/rfc822" },
        body: readable,
      }),
      message.raw.pipeTo(writable),
    ]);
    // The receiver's error texts are generic and hold no message content.
    const answer = (await response.text()).slice(0, 200);

    if (response.ok) {
      return;
    }
    if (PERMANENT.has(response.status)) {
      message.setReject(`Not accepted: ${answer}`);
      return;
    }
    throw new Error(`receiver unavailable (${response.status})`);
  },
};
