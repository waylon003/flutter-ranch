export async function select(p, root, field, label) {
  const direct = field ? root.locator('.n-select[aria-label="' + field + '"]:visible') : root.locator('.n-select:visible').first()
  const formItem = field
    ? root.locator('.n-form-item:visible').filter({ hasText: new RegExp('^' + field) }).locator('.n-select').first()
    : root.locator('.n-select:visible').first()
  const legacyLabel = field
    ? root.locator('label:has(.n-select):visible').filter({ hasText: new RegExp('^' + field) }).last()
    : root.locator('.n-select:visible').first()
  let trigger = direct
  if (field) {
    if (await direct.count()) trigger = direct
    else if (await formItem.count()) trigger = formItem
    else trigger = legacyLabel
  }
  await pickFromSelect(p, trigger, label)
}

export async function selectOptionByTestId(p, root, testId, label) {
  const trigger = root.getByTestId(testId)
  await trigger.click()
  const input = trigger.locator('input')
  if (await input.count()) {
    await input.fill(label)
    await input.press('Enter')
    return
  }
  await trigger.press('ArrowDown')
  await trigger.press('Enter')
}

async function pickFromSelect(p, trigger, label) {
  if (!label) {
    await trigger.hover()
    await trigger.locator('.n-base-clear').click()
    return
  }
  await trigger.locator('.n-base-selection').click()
  const searchInput = trigger.locator('input')
  if (await searchInput.count()) await searchInput.fill(label)
  const menu = p.locator('.n-select-menu:visible:not([class*="leave-active"])')
  await menu.getByText(label, { exact: true }).first().click()
  await menu.waitFor({ state: 'hidden' })
}

export async function fillInputByTestId(root, testId, value) {
  const target = root.getByTestId(testId)
  const tag = await target.evaluate(el => el.tagName.toLowerCase())
  const input = tag === 'input' || tag === 'textarea' ? target : target.locator('input, textarea').first()
  await input.fill(String(value))
  await input.blur()
}

export async function fillDateByTestId(root, testId, isoDate) {
  const picker = root.getByTestId(testId)
  const input = picker.locator('input').first()
  await input.click()
  await input.fill(isoDate)
  await input.press('Enter')
  await input.blur()
}

export async function toggleCheckboxByTestId(root, testId, checked = true) {
  const box = root.getByTestId(testId)
  const isChecked = (await box.getAttribute('aria-checked')) === 'true'
  if (isChecked !== checked) await box.click()
}

// 抽屉和弹窗只拍当前视口，避免长页面滚动后把固定遮罩拼进正文。
export async function capture(page, path) {
  await page.locator('.n-message:visible, .n-select-menu:visible').first().waitFor({ state: 'hidden' })
  if (await page.locator('.mobile-nav:visible').count()) {
    await page.waitForFunction(() => {
      const menu = document.querySelector('.mobile-nav')
      if (!menu) return false
      const rect = menu.getBoundingClientRect()
      return rect.left >= -0.5 && rect.right <= innerWidth && rect.width > 200
    })
  }
  const overlay = await page.locator('.panel-dialog:visible, .mobile-nav:visible, .lightbox:visible').count()
  await page.screenshot({ path, fullPage: !overlay, animations: 'disabled' })
}

export async function pickRanch(p, name) {
  await p.locator('.ranch-picker').click()
  await p.locator('.choices button').filter({ hasText: name }).first().click()
}

export async function account(p, name) {
  await p.locator('.account').click()
  await p.locator('.n-dropdown-option').filter({ hasText: name }).click()
}

export async function moreAction(page, row, name) {
  await row.getByRole('button', { name: '更多操作' }).click()
  await page.locator('.n-dropdown-option:visible').getByText(name, { exact: true }).last().click()
}
