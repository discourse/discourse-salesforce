export default {
  resource: "admin.adminPlugins.show",
  path: "/plugins",

  map() {
    this.route("salesforce-activity", { path: "activity" });
    this.route("salesforce-configurations", { path: "data-sync" }, function () {
      this.route("users-push", function () {
        this.route("new");
        this.route("edit", { path: "/:id/edit" });
      });
      this.route("topics-push", function () {
        this.route("new");
        this.route("edit", { path: "/:id/edit" });
      });
      this.route("users-pull", function () {
        this.route("new");
        this.route("edit", { path: "/:id/edit" });
      });
    });
    this.route("salesforce-segments", { path: "segments" }, function () {
      this.route("new");
      this.route("edit", { path: "/:id/edit" });
    });
    this.route("crm-card-templates", { path: "card-templates" }, function () {
      this.route("new");
      this.route("edit", { path: "/:id/edit" });
    });
  },
};
