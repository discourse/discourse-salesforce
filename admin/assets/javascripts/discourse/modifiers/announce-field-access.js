import { modifier } from "ember-modifier";

export default modifier(function announceFieldAccess(
  element,
  [a11y, error, ...warningLists]
) {
  if (error) {
    const message = [
      error.message,
      error.help?.guidance,
      ...(error.help?.requirements || []).map((item) => item.text),
    ];
    a11y.announce(message.filter(Boolean).join(" "), "assertive");
  } else {
    const warnings = warningLists.flat().join(" ");
    if (warnings) {
      a11y.announce(warnings);
    }
  }
});
