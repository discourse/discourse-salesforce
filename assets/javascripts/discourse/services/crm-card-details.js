import Service from "@ember/service";
import { ajax } from "discourse/lib/ajax";

export default class CrmCardDetails extends Service {
  #requests = new Map();
  #topicId;

  load(post) {
    if (post.topic_id !== this.#topicId) {
      this.#topicId = post.topic_id;
      this.#requests.clear();
    }

    const userId = post.user_id;
    if (!this.#requests.has(userId)) {
      const request = ajax(`/salesforce/posts/${post.id}/crm-card.json`);
      this.#requests.set(userId, request);
      request.catch(() => {
        if (this.#requests.get(userId) === request) {
          this.#requests.delete(userId);
        }
      });
    }

    return this.#requests.get(userId);
  }
}
