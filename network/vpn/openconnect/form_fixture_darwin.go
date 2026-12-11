//go:build vpnfixtures

package openconnect

/*
#include "provider.h"
#include <stdlib.h>
#include <string.h>

struct fixture_form {
  struct oc_auth_form form;
  struct oc_form_opt username, password;
  struct oc_form_opt_select group;
  struct oc_choice first, second;
  struct oc_choice *choices[2];
};

static struct fixture_form *new_fixture(void) {
  struct fixture_form *f = calloc(1, sizeof(*f));
  f->form.opts = &f->username;
  f->form.authgroup_opt = &f->group;
  f->username.type = OC_FORM_OPT_TEXT;
  f->username.name = "username";
  f->username.label = "Username";
  f->username.next = &f->password;
  f->password.type = OC_FORM_OPT_PASSWORD;
  f->password.name = "password";
  f->password.label = "Password";
  f->password.next = &f->group.form;
  f->group.form.type = OC_FORM_OPT_SELECT;
  f->group.form.name = "realm";
  f->group.form.label = "Realm";
  f->first.name = "first";
  f->first.label = "First";
  f->second.name = "second";
  f->second.label = "Second";
  f->choices[0] = &f->first;
  f->choices[1] = &f->second;
  f->group.choices = f->choices;
  f->group.nr_choices = 2;
  return f;
}

static void free_fixture(struct fixture_form *f) {
  aven_vpn_free_secret(f->username._value);
  aven_vpn_free_secret(f->password._value);
  // Select values point to parser-owned choice names, not allocated answers.
  free(f);
}
*/
import "C"

import (
	"context"
	"errors"
	"runtime/cgo"
	"unsafe"
)

type fixtureAuthentication struct{ realm string }

func (a fixtureAuthentication) Fill(context.Context, Form) (map[string]string, error) {
	return map[string]string{"username": "fixture", "password": "dummy-only", "realm": a.realm}, nil
}
func (fixtureAuthentication) OpenBrowser(context.Context, string) bool { return false }

func checkFormFixtures() error {
	if err := initSSL(); err != nil {
		return err
	}
	s := &session{ctx: context.Background(), auth: fixtureAuthentication{"first"}, commandFD: -1}
	handle := cgo.NewHandle(s)
	defer handle.Delete()
	s.vpn = C.aven_vpn_new(C.uintptr_t(handle))
	if s.vpn == nil {
		return errors.New("fixture VPN context unavailable")
	}
	defer C.openconnect_vpninfo_free(s.vpn)
	url := C.CString("https://vpn.invalid:8443")
	defer C.free(unsafe.Pointer(url))
	if C.openconnect_parse_url(s.vpn, url) != 0 {
		return errors.New("fixture URL rejected")
	}
	f := C.new_fixture()
	defer C.free_fixture(f)
	form, _, err := s.readForm(&f.form)
	if err != nil || form.Gateway != "https://vpn.invalid:8443" || len(form.Fields) != 3 || !form.Fields[1].Secret || len(form.Fields[2].Choices) != 2 || form.Fields[2].Value != "first" {
		return errors.New("authentication form fields were not preserved")
	}
	if AvenVPNAuthForm(C.uintptr_t(handle), &f.form) != C.OC_FORM_RESULT_OK || C.GoString(f.password._value) != "dummy-only" {
		return errors.New("authentication values were not applied")
	}
	redacted, _, err := s.readForm(&f.form)
	if err != nil || redacted.Fields[1].Value != "" {
		return errors.New("password was echoed in a subsequent form")
	}
	C.aven_vpn_free_secret(f.password._value)
	f.password._value = nil
	s.auth = fixtureAuthentication{"second"}
	if AvenVPNAuthForm(C.uintptr_t(handle), &f.form) != C.OC_FORM_RESULT_NEWGROUP || f.password._value != nil {
		return errors.New("realm switch applied a password before receiving its new form")
	}
	if AvenVPNAuthForm(C.uintptr_t(handle), &f.form) != C.OC_FORM_RESULT_OK || C.GoString(f.password._value) != "dummy-only" {
		return errors.New("realm switch repeated instead of filling its new authentication form")
	}
	f.group.nr_choices = 257
	if _, _, err := s.readForm(&f.form); err == nil {
		return errors.New("oversized choices accepted")
	}
	f.group.nr_choices = 2
	f.password.name = f.username.name
	if _, _, err := s.readForm(&f.form); err == nil {
		return errors.New("duplicate field names accepted")
	}
	f.username.next = &f.username
	if _, _, err := s.readForm(&f.form); err == nil {
		return errors.New("authentication field cycle accepted")
	}
	return nil
}
