import type { CloudflareConfig } from "cf/config";

export default {
  worker: {
    "name": "warmth",
    "compatibilityDate": "2026-12-08",
    "observability": {
      "enabled": true
    }
  }
} satisfies CloudflareConfig;
