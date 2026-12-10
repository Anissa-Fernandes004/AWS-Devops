// Tiny hash router (GitHub Pages has no server-side rewrites).
// URL shape: #/<page>?env=<env>
import { useSyncExternalStore } from "react";
import { isEnv } from "./format";
import type { Env } from "./types";

export const PAGES = ["overview", "infrastructure", "deployments", "environments", "scaling", "observability", "releases", "cost"] as const;
export type Page = (typeof PAGES)[number];

export interface Route {
  page: Page;
  env: Env;
}

export function parseHash(hash: string): Route {
  const [path, qs = ""] = hash.replace(/^#\/?/, "").split("?");
  const page = (PAGES as readonly string[]).includes(path) ? (path as Page) : "overview";
  const env = new URLSearchParams(qs).get("env");
  return { page, env: isEnv(env) ? env : "prod" };
}

export function href(route: Partial<Route>, current?: Route): string {
  const page = route.page ?? current?.page ?? "overview";
  const env = route.env ?? current?.env ?? "prod";
  return `#/${page}?env=${env}`;
}

let cached = { hash: "", route: parseHash("") };

function snapshot(): Route {
  if (cached.hash !== window.location.hash) cached = { hash: window.location.hash, route: parseHash(window.location.hash) };
  return cached.route;
}

export function useRoute(): Route {
  return useSyncExternalStore((l) => {
    window.addEventListener("hashchange", l);
    return () => window.removeEventListener("hashchange", l);
  }, snapshot);
}
