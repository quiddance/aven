#ifndef AVEN_WINDOWS_INTEGRATION_VIEW_H_
#define AVEN_WINDOWS_INTEGRATION_VIEW_H_

#include <functional>
#include <memory>
#include <vector>
#include <winrt/Windows.Data.Json.h>
#include <winrt/Microsoft.UI.Xaml.Controls.Primitives.h>

#include "../chromium/settings_shortcut_icon_bridge.h"
#include "SettingsStyle.h"

namespace aven::winui::integrations {
using Object = Windows::Data::Json::JsonObject;
using Value = Windows::Data::Json::JsonValue;
using Items = std::vector<Object>;
using Query = std::function<Object(const Object&)>;

inline hstring Text(const Object& data, const wchar_t* key) {
  return data.GetNamedString(key, L"");
}
inline bool Flag(const Object& data, const wchar_t* key) {
  return data.GetNamedBoolean(key, false);
}
inline int Number(const Object& data, const wchar_t* key) {
  return static_cast<int>(data.GetNamedNumber(key, 0));
}
inline Items Rows(const Object& data, const wchar_t* key) {
  Items result;
  if (data.HasKey(key)) {
    for (const auto& value : data.GetNamedArray(key))
      result.push_back(value.GetObject());
  }
  return result;
}
inline void Put(const Object& obj, const wchar_t* key, const hstring& value) {
  obj.SetNamedValue(key, Value::CreateStringValue(value));
}

// The Space menu supplies Chromium IDs and Core returns UUID strings.
// A profile change invalidates this particular menu even if the Space survives.
struct LiveSpace {
  hstring space;
  hstring profile;

  static bool Same(const hstring& left, const hstring& right) {
    return !left.empty() && left.size() == right.size() &&
           CompareStringOrdinal(left.c_str(), static_cast<int>(left.size()),
                                right.c_str(), static_cast<int>(right.size()),
                                TRUE) == CSTR_EQUAL;
  }

  bool Matches(const Object& data) const {
    return Same(space, Text(data, L"space")) &&
           Same(profile, Text(data, L"profile"));
  }

  hstring Name(const Object& data) const {
    if (!Matches(data) || Text(data, L"name").empty())
      return {};
    for (const auto& row : Rows(data, L"spaces")) {
      if (Same(space, Text(row, L"id")) && Same(profile, Text(row, L"profile")))
        return Text(row, L"name");
    }
    return {};
  }
};

inline Object Action(const wchar_t* op, const hstring& id = {}) {
  Object obj;
  Put(obj, L"op", op);
  Put(obj, L"id", id);
  return obj;
}
inline Object Call(void* context, IntegrationQuery run, const Object& data) {
  try {
    std::string response;
    if (run &&
        run(context, to_string(data.Stringify()).c_str(), &response,
            [](void* result, const char* json) {
              *static_cast<std::string*>(result) = json;
            }) &&
        !response.empty())
      return Object::Parse(to_hstring(response));
  } catch (const hresult_error&) {
  }
  Object failure;
  Put(failure, L"error", L"Couldn’t reach this browser window.");
  return failure;
}
inline Object Choice(const hstring& id, const hstring& name) {
  Object obj;
  Put(obj, L"id", id);
  Put(obj, L"name", name);
  return obj;
}
inline Items Range(int low, int high) {
  Items items;
  for (int i = low; i <= high; ++i)
    items.push_back(Choice(to_hstring(i), to_hstring(i)));
  return items;
}
inline Button Click(const hstring& label, std::function<void()> action) {
  Button button;
  button.Content(box_value(label));
  Automation::AutomationProperties::SetName(button, label);
  button.Click([action = std::move(action)](auto&&, auto&&) { action(); });
  return button;
}
inline StackPanel Bar() {
  StackPanel bar;
  bar.Orientation(Orientation::Horizontal);
  bar.Spacing(8);
  return bar;
}

struct Form {
  StackPanel rows;
  std::vector<std::function<void(const Object&)>> values;

  void Append(const wchar_t* title, const FrameworkElement& control) {
    Automation::AutomationProperties::SetName(control, title);
    AppendSettingsRow(rows, title, control);
  }
  void Read(const Object& obj) const {
    for (const auto& field : values)
      field(obj);
  }
  ToggleSwitch Toggle(const wchar_t* label, const wchar_t* key, bool enabled) {
    ToggleSwitch toggle;
    toggle.IsOn(enabled);
    Append(label, toggle);
    values.push_back([toggle, key](const Object& obj) {
      obj.SetNamedValue(key, Value::CreateBooleanValue(toggle.IsOn()));
    });
    return toggle;
  }
  TextBox Input(const wchar_t* label,
                const wchar_t* key,
                const hstring& value,
                bool multi = false) {
    TextBox box;
    box.Width(222);
    box.AcceptsReturn(multi);
    if (multi) {
      box.MinHeight(82);
      box.MaxHeight(150);
      box.TextWrapping(TextWrapping::Wrap);
    }
    box.Text(value);
    Append(label, box);
    values.push_back(
        [box, key](const Object& obj) { Put(obj, key, box.Text()); });
    return box;
  }
  void Secret() {
    PasswordBox box;
    box.Width(222);
    box.MaxLength(2400);
    Append(L"Access token", box);
    values.push_back(
        [box](const Object& obj) { Put(obj, L"token", box.Password()); });
  }
  ComboBox Select(const wchar_t* label,
                  const wchar_t* key,
                  const Items& items,
                  const hstring& value,
                  bool numeric = false) {
    ComboBox box;
    box.MaxWidth(222);
    int selected = 0;
    for (const auto& item : items) {
      if (Text(item, L"id") == value)
        selected = static_cast<int>(box.Items().Size());
      box.Items().Append(box_value(Text(item, L"name")));
    }
    if (!items.empty())
      box.SelectedIndex(selected);
    Append(label, box);
    values.push_back([box, items, key, numeric](const Object& obj) {
      const auto index = static_cast<size_t>(box.SelectedIndex());
      if (index >= items.size())
        return;
      auto id = Text(items[index], L"id");
      if (numeric)
        obj.SetNamedValue(key, Value::CreateNumberValue(_wtoi(id.c_str())));
      else
        Put(obj, key, id);
    });
    return box;
  }
  ComboBox Interval(const Object& data) {
    Items choices;
    for (const int m : {1, 5, 15, 30})
      choices.push_back(Choice(
          to_hstring(m), to_hstring(m) + (m == 1 ? L" minute" : L" minutes")));
    return Select(L"Refresh every", L"minutes", choices,
                  to_hstring(Number(data, L"minutes")), true);
  }
  void Customize(const Object& tab, const Items& filters) {
    Toggle(L"Show preview", L"enabled", Flag(tab, L"enabled"));
    Select(L"View", L"filter", filters, Text(tab, L"filter"));
    Select(L"Items", L"limit", Range(3, 10), to_hstring(Number(tab, L"limit")),
           true);
    Input(L"Account URL", L"url", Text(tab, L"url"))
        .PlaceholderText(L"Use pinned address");
  }
};

inline Object Scoped(const Object& data,
                     const wchar_t* op,
                     const Object& item) {
  Object request = Action(op, Text(item, L"id"));
  for (auto key : {L"space", L"profile"})
    Put(request, key, Text(data, key));
  for (auto key : {L"revision", L"service"})
    Put(request, key, Text(item, key));
  return request;
}

}  // namespace aven::winui::integrations
#endif
