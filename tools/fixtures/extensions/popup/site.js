chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message === "page-context") reply({ url: location.href });
  if (message === "form-context") reply({
    url: location.href,
    fields: Array.from(document.querySelectorAll("input"), input => input.autocomplete)
  });
});
