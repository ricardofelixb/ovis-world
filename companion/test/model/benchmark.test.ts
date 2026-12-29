import { expect, test } from "bun:test";
import { emptyWorld, reduce } from "../../src/model";
import { machine, row } from "./roster";

test("1,000 roster changes apply without accumulating rows", () => {
  let model = reduce(emptyWorld(), { kind: "snapshot", at: 0, machines: [machine([row()])] }).model;
  for (let at = 1; at < 1000; at++) {
    model = reduce(model, { kind: "roster", at, machine: machine([row({ status: at % 2 ? "working" : "idle" })]) }).model;
  }
  expect(Object.keys(model.agents)).toEqual(["conv:local:p1"]);
  expect(model.agents["conv:local:p1"]?.attention).toBe("working");
  expect(model.rev).toBe(1000);
});
