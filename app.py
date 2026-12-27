import pandas as pd
import streamlit as st

st.set_page_config(page_title="Zippto Night Owl", layout="wide")
st.title("Zippto Night Owl dashboard")
st.markdown("**Built by Alok**")

@st.cache_data
def load():
    d = pd.read_parquet("dashboard.parquet")
    d["week"] = pd.to_datetime(d["week"]).dt.strftime("%Y-%m-%d")
    return d

d = load()
for col, label in [("city", "City"), ("hour_band", "Hour band"),
                   ("week", "Week starting"), ("exp_group", "Experiment group")]:
    pick = st.sidebar.multiselect(label, sorted(d[col].unique()), placeholder="All")
    if pick:
        d = d[d[col].isin(pick)]
if d.empty:
    st.warning("No orders for this selection.")
    st.stop()

c = st.columns(6)
c[0].metric("Orders", f"{len(d):,}")
c[1].metric("GMV", f"₹{d.gmv.sum()/1e7:.2f} Cr")
c[2].metric("AOV", f"₹{d.gmv.mean():.2f}")
c[3].metric("Margin / order", f"₹{d.margin.mean():.2f}")
c[4].metric("Repeat rate", f"{(d.customer_id.value_counts() >= 2).mean():.1%}")
c[5].metric("On-time", f"{d.on_time.mean():.1%}")

def summary(by):
    g = d.groupby(by)
    out = g.agg(orders=("order_id", "size"), gmv=("gmv", "sum"), aov=("gmv", "mean"),
                margin_per_order=("margin", "mean"), on_time_pct=("on_time", "mean"))
    out["on_time_pct"] *= 100
    n = d.groupby([by, "customer_id"]).size()
    out["repeat_pct"] = (n >= 2).groupby(level=0).mean() * 100
    return out.round(2)

st.subheader("Weekly trend")
metric = st.selectbox("Metric", ["orders", "gmv", "aov", "margin_per_order", "repeat_pct", "on_time_pct"])
st.line_chart(summary("week")[metric])

st.subheader("Drill-down")
level = st.radio("Break down by", ["city", "hour_band", "hour", "exp_group", "store_id"], horizontal=True)
table = summary(level)
st.bar_chart(table["margin_per_order"])
st.dataframe(table, width="stretch")

city = st.selectbox("Open a city to see its stores", sorted(d.city.unique()))
d = d[d.city == city]
st.dataframe(summary("store_id"), width="stretch")
st.caption("Night = 00:00-04:00 IST. Night store cost (since 28 Sep) is spread over that city-week's night orders. "
           "Repeat rate = customers with 2+ orders within the current selection.")

st.subheader("Ask the data ")
q = st.text_input("Example: margin by city at night").lower()
if q:
    a = load()
    if "night" in q:
        a = a[a.hour < 4]
    elif "day" in q:
        a = a[a.hour >= 4]
    for name in a.city.unique():
        if name.lower() in q:
            a = a[a.city == name]
    metric = next((m for w, m in [("margin", "margin"), ("aov", "aov"), ("gmv", "gmv"),
                   ("time", "on_time"), ("order", "orders")] if w in q), None)
    if metric is None or a.empty:
        st.info("Try: orders, GMV, AOV, margin or on-time, plus night/day, a city, 'by city' or 'by week'.")
    else:
        by = "week" if "week" in q else "city" if "city" in q else None
        col, how = {"margin": ("margin", "mean"), "aov": ("gmv", "mean"), "gmv": ("gmv", "sum"),
                    "on_time": ("on_time", "mean"), "orders": ("order_id", "size")}[metric]
        res = a.groupby(by)[col].agg(how) if by else a[col].agg(how)
        if metric == "on_time":
            res = res * 100
        st.write(res)
