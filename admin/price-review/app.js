(() => {
  let baseUrl = "";
  let apiKey = "";
  let accessToken = "";
  let rows = [];
  let ingredients = [];
  const $ = (id) => document.getElementById(id);
  const text = (value) => value ?? "—";
  const numberOrNull = (id) => $(id).value.trim() === "" ? null : Number($(id).value);

  async function api(path, options = {}) {
    const response = await fetch(`${baseUrl}${path}`, {
      ...options,
      headers: {
        apikey: apiKey,
        Authorization: `Bearer ${accessToken || apiKey}`,
        "Content-Type": "application/json",
        Prefer: "return=representation",
        ...(options.headers || {}),
      },
    });
    if (!response.ok) {
      const detail = await response.text();
      throw new Error(`${response.status}: ${detail}`);
    }
    const body = await response.text();
    return body ? JSON.parse(body) : null;
  }

  async function signIn() {
    baseUrl = $("supabase-url").value.trim().replace(/\/$/, "");
    apiKey = $("publishable-key").value.trim();
    const email = $("email").value.trim();
    const password = $("password").value;
    if (!baseUrl) throw new Error("请填写 Supabase URL");
    try {
      const url = new URL(baseUrl);
      if (url.protocol !== "https:") throw new Error();
    } catch {
      throw new Error("Supabase URL 必须是有效的 https:// 地址");
    }
    if (!apiKey) throw new Error("请填写 Publishable / anon key");
    if (!email) throw new Error("请填写管理员邮箱");
    if (!password) throw new Error("请填写密码");

    const response = await fetch(`${baseUrl}/auth/v1/token?grant_type=password`, {
      method: "POST",
      headers: { apikey: apiKey, "Content-Type": "application/json" },
      body: JSON.stringify({ email, password }),
    });
    const result = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(result.error_description || result.msg || "登录失败");
    accessToken = result.access_token;
    $("password").value = "";
    $("publishable-key").value = "";
    $("login-panel").hidden = true;
    $("review-panel").hidden = false;
    $("sign-out").hidden = false;
    await loadData();
  }

  async function loadData() {
    $("status").textContent = "正在加载审核队列…";
    [rows, ingredients] = await Promise.all([
      api("/rest/v1/price_review_queue?select=*&order=observed_at.desc&limit=100"),
      api("/rest/v1/ingredients?select=id,name_zh&order=name_zh.asc&limit=2000"),
    ]);
    $("ingredient-options").replaceChildren(...ingredients.map((item) => {
      const option = document.createElement("option");
      option.value = item.name_zh;
      return option;
    }));
    $("status").textContent = "";
    render();
  }

  function filteredRows() {
    const filter = $("status-filter").value;
    return rows.filter((row) => {
      if (filter === "all") return true;
      if (filter === "needs_review") return row.review_status === "needs_review";
      if (filter === "matched") return row.match_status === "approved";
      if (filter === "suggested") return row.match_status === "suggested";
      if (filter === "unmatched") return !row.suggested_ingredient_id;
      if (filter === "parse_error") return (row.parse_flags || []).some((flag) => flag.includes("unparsed"));
      if (filter === "package_error") return (row.parse_flags || []).some((flag) => flag.startsWith("package_"));
      if (filter === "price_error") return (row.parse_flags || []).some((flag) => flag.includes("price_") || flag === "sale_above_regular");
      if (filter === "promotion") return Boolean(row.promotion_type);
      if (filter === "lidl_plus") return row.is_lidl_plus;
      return true;
    });
  }

  function render() {
    const visible = filteredRows();
    $("summary").textContent = `${visible.length} / ${rows.length} 条`;
    $("rows").replaceChildren(...visible.map((row) => {
      const tr = document.createElement("tr");
      tr.innerHTML = `
        <td><div class="product-name"></div><div class="muted parsed"></div><a target="_blank" rel="noopener">查看来源</a></td>
        <td><div class="package"></div><div class="muted flags"></div></td>
        <td><div class="prices"></div><div class="muted unit"></div></td>
        <td><div class="promotion"></div></td>
        <td><div class="ingredient"></div><div class="muted reason"></div></td>
        <td><span class="pill status-pill"></span></td>
        <td><button class="review">审核</button></td>`;
      tr.querySelector(".product-name").textContent = row.product_name_raw;
      const observed = row.observed_at ? new Date(row.observed_at).toLocaleString("zh-CN", { timeZone: "Europe/Dublin" }) : "—";
      tr.querySelector(".parsed").textContent = `${row.product_name} · 抓取 ${observed}`;
      const source = tr.querySelector("a"); source.href = row.source_url;
      tr.querySelector(".package").textContent = row.package_text || `${text(row.package_count)} × ${text(row.package_quantity)} ${text(row.package_unit)}`;
      tr.querySelector(".flags").textContent = (row.parse_flags || []).join(" · ");
      tr.querySelector(".prices").textContent = `普通 ${row.regular_price ? `€${row.regular_price}` : "—"} · 促销 ${row.sale_price ? `€${row.sale_price}` : "—"}`;
      tr.querySelector(".unit").textContent = row.unit_price ? `€${row.unit_price}/${row.unit_price_unit}` : "无单位价格";
      const promo = tr.querySelector(".promotion");
      promo.textContent = row.promotion_text || "—";
      if (row.is_lidl_plus) { const badge = document.createElement("span"); badge.className="pill plus"; badge.textContent="Lidl Plus"; promo.prepend(badge, document.createElement("br")); }
      tr.querySelector(".ingredient").textContent = row.suggested_ingredient_name || "未匹配";
      tr.querySelector(".reason").textContent = row.match_reason || "";
      const status = tr.querySelector(".status-pill"); status.textContent = row.review_status; if (row.review_status === "needs_review") status.classList.add("warn");
      tr.querySelector(".review").addEventListener("click", () => openReview(row));
      return tr;
    }));
  }

  function openReview(row) {
    $("candidate-id").value = row.candidate_id;
    $("dialog-product").textContent = row.product_name_raw;
    $("ingredient-name").value = row.suggested_ingredient_name || "";
    $("package-quantity").value = row.package_quantity ?? "";
    $("package-unit").value = row.package_unit ?? "";
    $("package-count").value = row.package_count ?? "";
    $("regular-price").value = row.regular_price ?? "";
    $("sale-price").value = row.sale_price ?? "";
    $("unit-price").value = row.unit_price ?? "";
    $("unit-price-unit").value = row.unit_price_unit ?? "";
    $("notes").value = "";
    $("dialog-warning").textContent = (row.parse_flags || []).length ? `需要检查：${row.parse_flags.join("、")}` : "";
    $("review-dialog").showModal();
  }

  async function review(action) {
    const ingredient = ingredients.find((item) => item.name_zh === $("ingredient-name").value.trim());
    if (action === "approve" && !ingredient) throw new Error("请从标准食材列表中选择一个食材");
    await api("/rest/v1/rpc/review_retail_price", {
      method: "POST",
      body: JSON.stringify({
        p_candidate_id: $("candidate-id").value,
        p_action: action,
        p_ingredient_id: ingredient?.id || null,
        p_package_quantity: numberOrNull("package-quantity"),
        p_package_unit: $("package-unit").value || null,
        p_package_count: numberOrNull("package-count"),
        p_regular_price: numberOrNull("regular-price"),
        p_sale_price: numberOrNull("sale-price"),
        p_unit_price: numberOrNull("unit-price"),
        p_unit_price_unit: $("unit-price-unit").value || null,
        p_notes: $("notes").value.trim() || null,
      }),
    });
    $("review-dialog").close();
    await loadData();
  }

  $("sign-in").addEventListener("click", () => signIn().catch((error) => alert(error.message)));
  $("sign-out").addEventListener("click", () => { accessToken=""; rows=[]; ingredients=[]; $("review-panel").hidden=true; $("login-panel").hidden=false; $("sign-out").hidden=true; });
  $("refresh").addEventListener("click", () => loadData().catch((error) => $("status").textContent=error.message));
  $("status-filter").addEventListener("change", render);
  $("approve").addEventListener("click", (event) => { event.preventDefault(); review("approve").catch((error) => $("dialog-warning").textContent=error.message); });
  $("unmatched").addEventListener("click", (event) => { event.preventDefault(); review("mark_unmatched").catch((error) => $("dialog-warning").textContent=error.message); });
  $("reject").addEventListener("click", (event) => { event.preventDefault(); review("reject").catch((error) => $("dialog-warning").textContent=error.message); });
})();
