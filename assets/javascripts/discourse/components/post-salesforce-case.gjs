import Component from "@glimmer/component";
import { service } from "@ember/service";
import ConditionalLoadingSpinner from "discourse/components/conditional-loading-spinner";
import { eq } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";
import CrmStatusCard from "./crm-status-card";

export default class PostSalesforceCase extends Component {
  static shouldRender(args) {
    return args.post.post_number === 1;
  }

  @service siteSettings;

  get topic() {
    return this.args.post.topic;
  }

  get loading() {
    return this.topic.salesforce_case_loading;
  }

  get case() {
    return this.topic.salesforce_case;
  }

  get caseUrl() {
    const instance = this.siteSettings.salesforce_instance_url.replace(
      /\/$/,
      ""
    );
    return `${instance}/${this.case.uid}`;
  }

  <template>
    <ConditionalLoadingSpinner @condition={{this.loading}}>
      {{#if this.case}}
        <CrmStatusCard
          class="salesforce-case"
          data-id={{this.case.id}}
          data-topic={{this.topic.id}}
          @icon="briefcase"
          @url={{this.caseUrl}}
          @openLabel={{i18n "salesforce.case.open"}}
          @statusLabel={{i18n "salesforce.case.status"}}
          @stages={{this.case.stages}}
          @currentId={{this.case.status}}
        >
          <:title>
            {{i18n "salesforce.case.title"}}
            <a href={{this.caseUrl}}>#{{this.case.number}}</a>
          </:title>
          <:status as |stage|>
            {{#unless (eq stage.label this.case.status)}}
              <span>{{i18n "salesforce.case.status"}}
                <strong>{{this.case.status}}</strong></span>
            {{/unless}}
          </:status>
        </CrmStatusCard>
      {{/if}}
    </ConditionalLoadingSpinner>
  </template>
}
