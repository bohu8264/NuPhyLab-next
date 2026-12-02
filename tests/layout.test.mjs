import test from "node:test";
import assert from "node:assert/strict";
import { layout } from "../shared/layout.mjs";
import geometry from "../ui/src/keyboard-geometry.json" with {type: "json"};

test("photo-aligned function row is contiguous and Insert retains LED 14", () => {
  const row = layout.filter((key) => key.y === 0);
  assert.equal(row.length, 15);
  row.forEach((key, x) => {
    assert.equal(key.x, x);
    assert.equal(key.w, 1);
  });
  assert.equal(row[14].index, 14);
  assert.equal(row[14].code, "Insert");
  assert.equal(row[14].label, "Ins");
  assert(
    !layout.some((key) => key.label === "旋钮"),
    "the separate dial is not assigned a speculative LED",
  );
  assert.deepEqual(
    layout.map((key) => key.index),
    Array.from({ length: 83 }, (_, i) => i),
    "existing RGB indices stay stable",
  );
});

test("Air75 V3 function keys and the digit row below them keep separate LED and preview locations", () => {
  const air = geometry["air75-v3"];
  for (let n = 1; n <= 12; n++) {
    const key = layout.find(key => key.code === "F" + n);
    assert.equal(key.index, n);
    assert.equal(key.y, 0);
    assert.equal(air.keyCodes[n], key.code);
  }
  const four = layout.find(key => key.code === "Digit4");
  assert.equal(four.index, 19);
  assert.equal(air.keyCodes[four.index], "Digit4");
  assert.equal(air.keys[4].x, air.keys[four.index].x);
  assert.ok(air.keys[4].y + air.keys[4].h < air.keys[four.index].y);
});

test("wide keys and rightmost column share the reference photo 16-unit grid", () => {
  for (const code of ["PageUp", "PageDown", "Home", "End", "ArrowRight"]) {
    const key = layout.find((key) => key.code === code);
    assert.equal(key.x, 15, code);
    assert.equal(key.w, 1, code);
  }
  const space = layout.find((key) => key.code === "Space");
  assert.equal(space.x, 3.75);
  assert.equal(space.w, 6.25);
  assert.equal(layout.find((key) => key.code === "CapsLock").w, 1.75);
  assert.equal(layout.find((key) => key.code === "ShiftLeft").w, 2.25);
  assert.equal(layout.find((key) => key.code === "ShiftRight").w, 1.75);
});
