import { on } from "@ember/modifier";
import { or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import dIcon from "discourse/ui-kit/helpers/d-icon";

function openSettings(event) {
  if (
    event.defaultPrevented ||
    event.button !== 0 ||
    event.ctrlKey ||
    event.metaKey ||
    event.shiftKey ||
    event.altKey
  ) {
    return;
  }
  event.preventDefault();
  event.stopPropagation();
  window.open(event.currentTarget.href, "_blank", "noopener,noreferrer");
}

<template>
  <div class="crm-field-load-error" ...attributes>
    {{#if @error.help}}
      <div class="crm-field-load-error__notice alert alert-error">
        {{dIcon "triangle-exclamation"}}
        {{@error.message}}
        <p class="crm-field-load-error__guidance">
          {{@error.help.guidance}}
        </p>
        {{#if @error.help.requirements.length}}
          <ul class="crm-field-load-error__requirements">
            {{#each @error.help.requirements as |item|}}
              <li>
                {{#if item.code}}
                  <code>{{item.text}}</code>
                {{else}}
                  {{item.text}}
                {{/if}}
              </li>
            {{/each}}
          </ul>
        {{/if}}
        {{#if @error.help.settings_link}}
          <a
            class="crm-field-load-error__settings-link"
            href={{@error.help.settings_link.url}}
            target="_blank"
            rel="noopener noreferrer"
            {{on "click" openSettings}}
          >
            {{@error.help.settings_link.label}}
            {{dIcon "up-right-from-square"}}
          </a>
        {{/if}}
      </div>
    {{else}}
      <@alert @type="error">{{@error.message}}</@alert>
    {{/if}}
    <DButton
      class="btn-default crm-field-load-error__retry"
      @action={{@retry}}
      @disabled={{@retryDisabled}}
      @icon="arrows-rotate"
      @label={{if
        (or @retryAccess @error.help)
        "salesforce.guided_sync.access_help.retry"
        "salesforce.guided_sync.retry_fields"
      }}
    />
  </div>
</template>
