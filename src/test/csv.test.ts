import { describe, it, expect } from "vitest";
import { csvCell, csvRow } from "@/lib/csv";

describe("csvCell", () => {
  it("neutralises text that would run as a spreadsheet formula", () => {
    expect(csvCell("=HYPERLINK(\"http://x\")")).toBe("\"'=HYPERLINK(\"\"http://x\"\")\"");
    expect(csvCell("+1+1")).toBe("'+1+1");
    expect(csvCell("-cmd")).toBe("'-cmd");
    expect(csvCell("@SUM(A1)")).toBe("'@SUM(A1)");
    expect(csvCell("  =1+1")).toBe("'  =1+1");
  });
  it("keeps numbers and ordinary text unchanged", () => {
    expect(csvCell(-250)).toBe("-250");
    expect(csvCell("-250.50")).toBe("-250.50");
    expect(csvCell("Silk Saree")).toBe("Silk Saree");
    expect(csvCell(null)).toBe("");
  });
  it("quotes commas and quotes", () => {
    expect(csvRow(["a,b", 'say "hi"', 3])).toBe('"a,b","say ""hi""",3');
  });
});
