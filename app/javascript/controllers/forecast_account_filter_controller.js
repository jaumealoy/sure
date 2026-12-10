import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  selectShortcut(event) {
    const accountIds = new Set(
      event.currentTarget.dataset.accountIds.split(","),
    );
    const savedSelection = this.element.querySelector(
      '[name="account_set_id"]',
    );
    if (savedSelection) savedSelection.value = "";

    this.element
      .querySelectorAll('input[name="account_ids[]"]')
      .forEach((input) => {
        input.checked = accountIds.has(input.value);
      });
  }

  clearSavedSelection() {
    const savedSelection = this.element.querySelector(
      '[name="account_set_id"]',
    );
    if (savedSelection) savedSelection.value = "";
  }
}
