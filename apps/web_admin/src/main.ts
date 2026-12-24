import { createApp } from 'vue'
import { createPinia } from 'pinia'
import { createRouter, createWebHistory } from 'vue-router'
import { homePath, loginPath, useSession } from './session'
import { i18n } from './messages'
import './styles/tokens.css'
import App from './App.vue'
import 'virtual:uno.css'
import './style.css'
import './ranch/workspace.css'

const login = () => import('./LoginView.vue')
const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: '/ranch/overview' },
    { path: '/login', component: login },
    { path: '/ranch', redirect: '/ranch/overview' },
    { path: '/ranch/overview', component: () => import('./RanchOverview.vue') },
    { path: '/ranch/zones', component: () => import('./ranch/ZonesPage.vue') },
    { path: '/ranch/devices', component: () => import('./ranch/DevicesPage.vue') },
    { path: '/ranch/wool', component: () => import('./ranch/WoolPage.vue') },
    { path: '/ranch/camera', component: () => import('./ranch/CameraPage.vue') },
    { path: '/ranch/livestock', component: () => import('./ranch/LivestockPage.vue') },
    { path: '/ranch/tasks', component: () => import('./ranch/TasksPage.vue') },
    { path: '/ranch/calendar', component: () => import('./ranch/CalendarPage.vue') },
    { path: '/ranch/inventory', component: () => import('./ranch/InventoryPage.vue') },
    { path: '/ranch/assets', component: () => import('./ranch/FixedAssetsPage.vue') },
    { path: '/ranch/enterprises', component: () => import('./ranch/EnterprisesPage.vue') },
    { path: '/ranch/finance', component: () => import('./ranch/FinancePage.vue') },
    { path: '/ranch/settings', component: () => import('./ranch/RanchSettingsPage.vue') },
    { path: '/ranch/members', component: () => import('./ranch/MembersPage.vue') },
    { path: '/admin', redirect: '/admin/device-registry' },
    { path: '/admin/login', component: login },
    { path: '/admin/overview', component: () => import('./admin/OpsOverview.vue') },
    { path: '/admin/device-registry', component: () => import('./DeviceRegistry.vue') },
    { path: '/admin/ranches', component: () => import('./admin/CustomersPage.vue') },
    { path: '/admin/feedback', component: () => import('./admin/FeedbackPage.vue') },
    { path: '/admin/releases', component: () => import('./admin/ReleasesPage.vue') },
    { path: '/admin/legal', component: () => import('./admin/LegalPage.vue') },
    { path: '/admin/settings', component: () => import('./admin/SettingsPage.vue') },
    { path: '/admin/:pathMatch(.*)*', redirect: '/admin/device-registry' },
    { path: '/:pathMatch(.*)*', redirect: '/' },
  ],
})
router.beforeEach(to => {
  const scope = to.path.startsWith('/admin/') ? 'admin' : 'ranch'
  const loggedIn = !!useSession().sessions[scope]
  if (!loggedIn && to.path !== loginPath(scope)) return loginPath(scope)
  if (loggedIn && to.path === loginPath(scope)) return homePath(scope)
})

createApp(App).use(createPinia()).use(i18n).use(router).mount('#app')
