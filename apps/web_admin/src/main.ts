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

const router = createRouter({
  history: createWebHistory(),
  routes: [
    { path: '/', redirect: homePath },
    { path: loginPath, component: () => import('./LoginView.vue') },
    { path: '/ranch', redirect: homePath },
    { path: homePath, component: () => import('./RanchOverview.vue') },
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
    { path: '/admin', redirect: homePath },
    { path: '/admin/:pathMatch(.*)*', redirect: homePath },
    { path: '/:pathMatch(.*)*', redirect: '/' },
  ],
})
router.beforeEach(to => {
  const loggedIn = !!useSession().sessions.ranch
  if (!loggedIn && to.path !== loginPath) return loginPath
  if (loggedIn && to.path === loginPath) return homePath
})

createApp(App).use(createPinia()).use(i18n).use(router).mount('#app')
