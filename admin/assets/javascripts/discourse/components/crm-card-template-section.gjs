import Component from "@glimmer/component";
import { concat } from "@ember/helper";
import { action } from "@ember/object";
import { not, or } from "discourse/truth-helpers";
import DButton from "discourse/ui-kit/d-button";
import DReorderableList from "discourse/ui-kit/d-reorderable-list";
import { i18n } from "discourse-i18n";
import {
  MAX_SECTION_FIELDS,
  MAX_SECTION_TITLE_LENGTH,
  withStored,
} from "discourse/plugins/discourse-salesforce/discourse/lib/crm-card-templates";
import { propertyLabel } from "discourse/plugins/discourse-salesforce/discourse/lib/crm-segments";

const INDEX_KEY = "@index";
const TITLE_VALIDATION = `length:0,${MAX_SECTION_TITLE_LENGTH}`;

export default class CrmCardTemplateSection extends Component {
  get canAddField() {
    const { section, source } = this.args;
    return (
      section.fields.length <
      Math.min(MAX_SECTION_FIELDS, source.properties.length)
    );
  }

  @action
  addField() {
    this.args.onChangeFields([...this.args.section.fields, { property: null }]);
  }

  @action
  canRemoveField() {
    return this.args.section.fields.length > 1;
  }

  @action
  fieldLabel({ property }) {
    return property
      ? propertyLabel(property, this.args.source.properties)
      : i18n("salesforce.card_templates.new_field");
  }

  @action
  fieldOptions({ property }) {
    const { section, source } = this.args;
    const taken = section.fields
      .map((field) => field.property)
      .filter((id) => id && id !== property);
    return withStored(
      source.properties.filter(({ id }) => !taken.includes(id)),
      source,
      property
    );
  }

  @action
  moveField({ proposedToItems }) {
    this.args.onChangeFields([...proposedToItems]);
  }

  position(index) {
    return index + 1;
  }

  @action
  removeField(_field, index) {
    this.args.onChangeFields(
      this.args.section.fields.filter((_, position) => position !== index)
    );
  }

  <template>
    <li class="crm-card-template-section" ...attributes>
      <div class="crm-card-template-section__actions">
        {{#if (or @onMoveUp @onMoveDown)}}
          <DButton
            class="btn-default btn-small"
            @action={{@onMoveUp}}
            @disabled={{not @onMoveUp}}
            @icon="arrow-up"
            @title="reorder.move_up"
          />
          <DButton
            class="btn-default btn-small"
            @action={{@onMoveDown}}
            @disabled={{not @onMoveDown}}
            @icon="arrow-down"
            @title="reorder.move_down"
          />
        {{/if}}
        <DButton
          class="btn-default btn-small"
          @action={{@onRemove}}
          @icon="trash-can"
          @title="salesforce.card_templates.delete_section"
        />
      </div>

      <@collection.Object as |section|>
        <section.Field
          @name="title"
          @showOptional={{false}}
          @title={{i18n "salesforce.card_templates.section_title"}}
          @type="input"
          @validation={{TITLE_VALIDATION}}
          as |field|
        >
          <field.Control />
        </section.Field>

        <@form.Container
          @direction="column"
          @title={{i18n "salesforce.card_templates.section_fields"}}
        >
          <DReorderableList
            class="crm-card-template-section__fields"
            @items={{@section.fields}}
            @key={{INDEX_KEY}}
            @label={{this.fieldLabel}}
            @onMove={{this.moveField}}
            @onRemove={{this.removeField}}
            @removable={{this.canRemoveField}}
          >
            <:row as |item row|>
              <section.Object @name={{concat "fields." row.index}} as |object|>
                <object.Field
                  @name="property"
                  @showTitle={{false}}
                  @title={{i18n
                    "salesforce.card_templates.section_field"
                    number=(this.position row.index)
                  }}
                  @type="select"
                  @validation="required"
                  as |field|
                >
                  <field.Control
                    @labelField="label"
                    @options={{this.fieldOptions item}}
                  />
                </object.Field>
              </section.Object>
            </:row>
          </DReorderableList>
          {{#if this.canAddField}}
            <@form.Button
              class="btn-default btn-small"
              @action={{this.addField}}
              @label="salesforce.card_templates.add_field"
            />
          {{/if}}
        </@form.Container>
      </@collection.Object>
    </li>
  </template>
}
