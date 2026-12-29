import { not } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DConditionalLoadingSpinner from "discourse/ui-kit/d-conditional-loading-spinner";
import DFloatingSidePanel from "discourse/ui-kit/d-floating-side-panel";
import { i18n } from "discourse-i18n";
import { providerLabel } from "../lib/sync-configuration";
import CrmContactDetails from "./crm-contact-details";

const CrmContactPanel = <template>
  <DFloatingSidePanel
    @byline={{@model.synced}}
    @fullHeight={{true}}
    @onClose={{@closePanel}}
    @title={{i18n "salesforce.crm_card.record"}}
    as |panel|
  >
    <panel.Body>
      <CrmContactDetails @contact={{@model}} />
      {{#if @model.loading}}
        <DConditionalLoadingSpinner @condition={{true}} />
      {{/if}}
    </panel.Body>
    <panel.Footer>
      <DButton
        inert={{not @model.url}}
        rel="noopener noreferrer"
        target="_blank"
        @display="link"
        @href={{@model.url}}
        @suffixIcon="up-right-from-square"
        @translatedLabel={{i18n
          "salesforce.crm_card.open_in"
          provider=(providerLabel @model.provider)
        }}
      />
    </panel.Footer>
  </DFloatingSidePanel>
</template>;

export default CrmContactPanel;
