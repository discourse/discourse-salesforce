import dIcon from "discourse/ui-kit/helpers/d-icon";
import { i18n } from "discourse-i18n";
import announceMessage from "discourse/plugins/discourse-salesforce/discourse/modifiers/announce-message";

<template>
  {{#if @passed}}
    {{#let (i18n "salesforce.guided_sync.access_help.passed") as |message|}}
      <div
        class="crm-permission-status"
        ...attributes
        {{announceMessage message}}
      >
        {{dIcon "check"}}
        {{message}}
      </div>
    {{/let}}
  {{/if}}
</template>
