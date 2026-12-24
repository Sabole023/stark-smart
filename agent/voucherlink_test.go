package main

import (
	"strings"
	"testing"
)

func TestShopeeLink(t *testing.T) {
	ok := "https://shopee.vn/voucher/details?evcode=QUJD%3D%3D&promotionId=12&signature=ab&source=0"
	for in, want := range map[string]string{
		ok: ok, "/voucher/details?promotionId=12": "https://shopee.vn/voucher/details?promotionId=12",
		"http://shopee.vn/a": "", "https://shopee.vn.evil.com/a": "", "https://evil.com/shopee.vn": "", "//evil.com/a": "",
		"javascript:alert(1)": "", "https://a@shopee.vn/": "", "https://shopee.vn@evil.com/": "", "": "",
		"https://shopee.vn/" + strings.Repeat("a", 800): "",
	} {
		if got := shopeeLink(in); got != want {
			t.Fatalf("%q -> %q", in, got)
		}
	}
}

func TestVoucherClean(t *testing.T) {
	v := VoucherItem{Start: "2026-12-25T00:00", End: "theo khung", Used: 140, Type: "x"}
	v.clean()
	if v.Start == "" || v.End != "" || v.Used != 0 || v.Type != "" {
		t.Fatalf("%+v", v)
	}
}
