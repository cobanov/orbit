# Orbit camera demo

The Stageshow device-pair composition frames the real Three.js viewer on the left.
The phone uses a still of the same file at a second angle in the dark web viewer.
The compact layout keeps the camera and controls and removes the phone.

The Act script plays Focus, pauses, shows the mesh and returns to the shaded camera.
The tour runs once. A pointer press or keyboard interaction hands control to the visitor.
With reduced motion the scene starts paused. The local poster covers loading and missing WebGL.

## Rehearsal

The 1360 and 390 px film gates passed. The software renderer dropped samples during
screen capture, so the contact sheets were checked visually as well. This did not
measure frame rate on physical devices. We adjusted the button strip insets, kept the
play and pause icons mounted and moved the camera body slightly during focus to
keep the front of the extended lens inside the crop.

Serve the site as described in the README. Run `node showcase/check.mjs` from the
repository root to check responsive fit, language switching and interactive controls.
Set CHROME_PATH to an installed Chromium executable if Chrome is unavailable.
