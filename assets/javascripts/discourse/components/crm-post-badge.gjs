import Component from "@glimmer/component";
import CrmBadge from "./crm-badge";

export default class CrmPostBadge extends Component {
  static shouldRender(args) {
    return !!args.post?.crm_card;
  }

  <template><CrmBadge @card={{@post.crm_card}} @post={{@post}} /></template>
}
