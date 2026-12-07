(() => {
  const root = document.documentElement;
  const system = matchMedia("(prefers-color-scheme: dark)");
  const url = new URL(location.href);
  const themeKey = "iosparkle-theme";
  const isTheme = (value) => value === "light" || value === "dark";
  const requested = url.searchParams.get("theme");
  const copy = {
    en: {
      theme: { dark: "Switch to dark theme", light: "Switch to light theme" },
      copied: "Copied",
      copiedStatus: "Copied to clipboard.",
      loadFailed: "Could not load the chapter. Open the Raw Markdown link or try again.",
      tryAgain: "Try again",
      prompt: (href) => `Read ${href} and set up iOSparkle.`,
    },
    "zh-Hans": {
      theme: { dark: "切换到深色主题", light: "切换到浅色主题" },
      copied: "已复制",
      copiedStatus: "已复制到剪贴板。",
      loadFailed: "无法加载本章。请打开原始 Markdown 链接或重试。",
      tryAgain: "重试",
      prompt: (href) => `阅读 ${href} 并帮我配置好 iOSparkle。`,
    },
    "zh-Hant": {
      theme: { dark: "切換為深色主題", light: "切換為淺色主題" },
      copied: "已複製",
      copiedStatus: "已複製到剪貼簿。",
      loadFailed: "無法載入本章。請開啟原始 Markdown 連結或再試一次。",
      tryAgain: "再試一次",
      prompt: (href) => `閱讀 ${href} 並幫我設定好 iOSparkle。`,
    },
  };
  const text = copy[root.lang] || copy.en;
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
      toggle.setAttribute("aria-label", text.theme[next]);
    }
    // An explicit ?theme= stays with the reader when they switch language.
    if (isTheme(requested)) {
      for (const option of document.querySelectorAll(".lang-option")) {
        const href = option.getAttribute("href").split("?")[0];
        option.setAttribute("href", `${href}?theme=${root.dataset.theme}`);
      }
    }
  }

  applyTheme();
  system.addEventListener("change", applyTheme);

  function legacyCopy(value) {
    const field = document.createElement("textarea");
    field.className = "visually-hidden";
    field.readOnly = true;
    field.value = value;
    document.body.append(field);
    field.select();
    field.setSelectionRange(0, field.value.length);
    try {
      return document.execCommand("copy");
    } finally {
      field.remove();
    }
  }

  async function writeClipboard(value) {
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(value);
        return true;
      }
    } catch {
      // Try the user-initiated selection when clipboard permission is denied.
    }
    try {
      return legacyCopy(value);
    } catch {
      return false;
    }
  }

  function enhancePickers() {
    for (const picker of document.querySelectorAll("[data-lang-picker], [data-chapter-picker]")) {
      const summary = picker.querySelector("summary");
      if (!summary) continue;
      const close = (restoreFocus) => {
        if (!picker.open) return;
        picker.open = false;
        if (restoreFocus) summary.focus();
      };
      document.addEventListener("click", (event) => {
        if (!picker.contains(event.target)) close(false);
      });
      picker.addEventListener("focusout", (event) => {
        if (event.relatedTarget && !picker.contains(event.relatedTarget)) close(false);
      });
      document.addEventListener("keydown", (event) => {
        if (event.key === "Escape" && picker.open) {
          event.preventDefault();
          close(true);
        }
      });
    }
  }

  document.addEventListener("DOMContentLoaded", () => {
    applyTheme();
    enhancePickers();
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
      const resetCopyButton = () => {
        label.textContent = originalLabel;
        delete button.dataset.copied;
        button.style.minWidth = "";
      };
      button.addEventListener("click", async () => {
        let value;
        try {
          value = button.dataset.copy === "chapter"
            ? chapterText ?? await prefetch ?? await fetchChapter()
            : text.prompt(document.querySelector("[data-agent-index]").href);
        } catch {
          status.textContent = text.loadFailed;
          label.textContent = text.tryAgain;
          return;
        }
        status.textContent = "";
        const copied = await writeClipboard(value);
        button.focus({ preventScroll: true });
        clearTimeout(resetTimer);
        if (copied) {
          button.style.minWidth = `${Math.ceil(button.getBoundingClientRect().width)}px`;
          button.dataset.copied = "true";
          label.textContent = text.copied;
          status.textContent = text.copiedStatus;
          resetTimer = setTimeout(resetCopyButton, 2200);
        } else {
          resetCopyButton();
          const dialog = document.querySelector(".copy-dialog");
          const field = dialog.querySelector("textarea");
          field.value = value;
          dialog.showModal();
          field.focus();
          field.select();
        }
      });
    }
  });
})();
