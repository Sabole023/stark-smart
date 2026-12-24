# Sample voucher reports for the CI pictures (hex of the JSON the app caches).
import datetime as d, json
tz = d.timezone(d.timedelta(hours=7)); now = d.datetime.now(tz); iso = lambda t: t.strftime("%Y-%m-%dT%H:%M")
end = iso((now + d.timedelta(days=8)).replace(hour=23, minute=59)); L = "https://shopee.vn/voucher/details?promotionId=1"
def v(n, val, m, **k): return dict(name=n, value=val, min=m, status="ok", **k)
print(json.dumps([dict(time=int(now.timestamp()) - 600, task="Săn mã Shopee", status="ok", message="", items=[
    v("Xtra toàn sàn 20%", "Giảm 20% tối đa 300K", "Đơn từ 500K", end=end, type="xtra", link=L),
    v("VIP · Toàn sàn 25%", "Giảm 25% tối đa 200K", "Đơn từ 0đ", end=end, used=98, type="vip", link=L),
    v("VIP · Shopee Live 30%", "Giảm 30% tối đa 200K", "Đơn từ 0đ"),
    v("VIP · Mua 3 giảm 35%", "Giảm 35% tối đa 150K", "Mua từ 3 sản phẩm", end=iso(now.replace(hour=23, minute=59)), type="vip", link=L),
    v("Xtra toàn sàn 25%", "Giảm 25% tối đa 100K", "Đơn từ 100K", start=iso((now + d.timedelta(days=2)).replace(hour=0, minute=0)), end=end, type="xtra", link=L)])]).encode().hex())
