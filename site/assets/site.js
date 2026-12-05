(() => {
  const root = document.documentElement;
  const system = matchMedia("(prefers-color-scheme: dark)");
  const url = new URL(location.href);
  const themeKey = "iosparkle-theme";
  const isTheme = (value) => value === "light" || value === "dark";
  const requested = url.searchParams.get("theme");
  let selected = isTheme(requested) ? requested : null;
  if (!selected) {
    try {
      const saved = localStorage.getItem(themeKey);
      if (isTheme(saved)) selected = saved;
    } catch {
      // The system preference still works when storage is unavailable.
    }
  }

  function applyTheme() {
    root.dataset.theme = selected || (system.matches ? "dark" : "light");
    const toggle = document.querySelector("[data-theme-toggle]");
    if (toggle) {
      const next = root.dataset.theme === "dark" ? "light" : "dark";
      toggle.setAttribute("aria-label", `Switch to ${next} theme`);
    }
  }

  applyTheme();
  system.addEventListener("change", applyTheme);

  function legacyCopy(text) {
    const field = document.createElement("textarea");
    field.className = "visually-hidden";
    field.readOnly = true;
    field.value = text;
    document.body.append(field);
    field.select();
    field.setSelectionRange(0, field.value.length);
    try {
      return document.execCommand("copy");
    } finally {
      field.remove();
    }
  }

  async function copy(text) {
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(text);
        return true;
      }
    } catch {
      // Try the user-initiated selection when clipboard permission is denied.
    }
    try {
      return legacyCopy(text);
    } catch {
      return false;
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    applyTheme();
    document.querySelector("[data-theme-toggle]").addEventListener("click", () => {
      selected = root.dataset.theme === "dark" ? "light" : "dark";
      applyTheme();
      try {
        localStorage.setItem(themeKey, selected);
      } catch {
        // Keep the selected theme for the current page.
      }
      if (isTheme(requested)) {
        url.searchParams.set("theme", selected);
        history.replaceState(null, "", url);
      }
    });

    const status = document.querySelector("[data-copy-status]");
    const rawLink = document.querySelector("[data-raw-markdown]");
    // Fetch ahead of the click so the clipboard call can use the user gesture.
    let chapterText;
    const fetchChapter = async () => {
      const response = await fetch(rawLink.href);
      if (!response.ok) throw new Error("Markdown request failed");
      chapterText = new TextDecoder("utf-8", { ignoreBOM: true }).decode(await response.arrayBuffer());
      return chapterText;
    };
    const prefetch = rawLink && fetchChapter().catch(() => null);

    for (const button of document.querySelectorAll("[data-copy]")) {
      const label = button.querySelector("span");
      const originalLabel = label.textContent;
      let resetTimer;
      button.addEventListener("click", async () => {
        let text;
        try {
          text = button.dataset.copy === "chapter"
            ? chapterText ?? await prefetch ?? await fetchChapter()
            : `Read ${document.querySelector("[data-agent-index]").href} and set up iOSparkle.`;
        } catch {
          status.textContent = "Could not load the chapter. Open the Raw Markdown link or try again.";
          label.textContent = "Try again";
          return;
        }
        clearTimeout(resetTimer);
        status.textContent = "";
        const copied = await copy(text);
        button.focus({ preventScroll: true });
        if (copied) {
          label.textContent = "Copied";
          status.textContent = "Copied to clipboard.";
          resetTimer = setTimeout(() => { label.textContent = originalLabel; }, 2200);
        } else {
          label.textContent = originalLabel;
          const dialog = document.querySelector(".copy-dialog");
          const field = dialog.querySelector("textarea");
          field.value = text;
          dialog.showModal();
          field.focus();
          field.select();
        }
      });
    }
  });
})();
