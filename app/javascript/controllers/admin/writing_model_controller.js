import { Controller } from "@hotwired/stimulus"

// Picks the provider, model, and reasoning effort for a voice note's drafts.
// Each provider has its own model select; only the visible one is enabled, so
// only it submits. Efforts come from the selected model's option.
const PREFERRED_EFFORT = "high"

export default class extends Controller {
  static targets = ["provider", "model", "efforts", "effort"]

  selectProvider() {
    const provider = this.providerTargets.find((radio) => radio.checked)?.value

    this.modelTargets.forEach((select) => {
      const active = select.dataset.provider === provider
      select.hidden = !active
      select.disabled = !active
    })

    this.selectModel()
  }

  selectModel() {
    const select = this.modelTargets.find((target) => !target.disabled)
    const option = select?.selectedOptions[0]
    const supported = (option?.dataset.efforts || "").split(" ").filter(Boolean)

    this.effortTargets.forEach((radio) => {
      const available = supported.includes(radio.value)
      radio.disabled = !available
      radio.closest("label").hidden = !available
      if (!available) radio.checked = false
    })

    this.effortsTarget.hidden = supported.length === 0
    if (supported.length > 0 && !this.effortTargets.some((radio) => radio.checked)) {
      this.checkEffort(supported.includes(PREFERRED_EFFORT) ? PREFERRED_EFFORT : supported.at(-1))
    }
  }

  checkEffort(value) {
    const radio = this.effortTargets.find((target) => target.value === value)
    if (radio) radio.checked = true
  }
}
