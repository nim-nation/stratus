import '@inertiajs/core'

declare module '@inertiajs/core' {
  interface InertiaConfig {
    flashDataType: { success?: string }
    sharedPageProps: {
      app: string
      auth: { user: string; role: string }
    }
  }
}