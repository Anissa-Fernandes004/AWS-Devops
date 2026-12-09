import { describe, expect, it } from "vitest";
import { href, parseHash } from "./router";

describe("router", () => {
  it("parses page and env", () => {
    expect(parseHash("#/scaling?env=staging")).toEqual({ page: "scaling", env: "staging" });
  });
  it("defaults unknown values", () => {
    expect(parseHash("")).toEqual({ page: "overview", env: "prod" });
    expect(parseHash("#/nope?env=qa")).toEqual({ page: "overview", env: "prod" });
  });
  it("builds links keeping the current env", () => {
    expect(href({ page: "cost" }, { page: "overview", env: "dev" })).toBe("#/cost?env=dev");
  });
});
