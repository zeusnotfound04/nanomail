import type { MetadataRoute } from "next";
import { SITE_URL } from "@/lib/site";

// /v1/inbox is deliberately not disallowed here: crawlers must be able to fetch
// it to see its noindex, otherwise linked inbox URLs can still be indexed.
export default function robots(): MetadataRoute.Robots {
  return {
    rules: { userAgent: "*", allow: "/" },
    sitemap: `${SITE_URL}/sitemap.xml`,
  };
}
