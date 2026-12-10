import { describe, expect, it } from "vitest";
import { bytes, duration, isEnv, parseDeployMark, relativeTime, shaFromKey } from "./format";

describe("format", () => {
  const now = new Date("2026-12-09T12:00:00Z");

  it("relativeTime", () => {
    expect(relativeTime("2026-12-09T11:59:50Z", now)).toBe("just now");
    expect(relativeTime("2026-12-09T11:55:00Z", now)).toBe("5 minutes ago");
    expect(relativeTime("2026-12-09T10:00:00Z", now)).toBe("2 hours ago");
    expect(relativeTime("2026-12-08T12:00:00Z", now)).toBe("1 day ago");
    expect(relativeTime("2026-12-09T13:00:00Z", now)).toBe("in 1 hour");
  });

  it("duration", () => {
    expect(duration("2026-12-09T12:00:00Z", "2026-12-09T12:00:42Z")).toBe("42s");
    expect(duration("2026-12-09T12:00:00Z", "2026-12-09T12:03:07Z")).toBe("3m 07s");
    expect(duration("2026-12-09T12:00:00Z", null)).toBe("running");
  });

  it("bytes", () => {
    expect(bytes(512)).toBe("512 B");
    expect(bytes(5_000_000)).toBe("5.0 MB");
  });

  it("shaFromKey", () => {
    expect(shaFromKey("builds/9f8e7d6.zip")).toBe("9f8e7d6");
    expect(shaFromKey("nope")).toBeNull();
  });

  it("parseDeployMark", () => {
    expect(parseDeployMark("d-ABC:success")).toEqual({ id: "d-ABC", ok: true });
    expect(parseDeployMark("5324183c:Succeeded")).toEqual({ id: "5324183c", ok: true });
    expect(parseDeployMark("d-ABC:failure")).toEqual({ id: "d-ABC", ok: false });
    expect(parseDeployMark(undefined)).toBeNull();
  });

  it("isEnv", () => {
    expect(isEnv("prod")).toBe(true);
    expect(isEnv("qa")).toBe(false);
  });
});
