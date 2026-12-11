import { service } from "@ember/service";
import Modifier from "ember-modifier";

export default class AnnounceMessage extends Modifier {
  @service a11y;

  modify(_element, [message]) {
    if (message) {
      this.a11y.announce(message);
    }
  }
}
