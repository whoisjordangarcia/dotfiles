# Recipes

## Landing page

```tsx
<Hero eyebrow="Now in beta" title="..." description="..." actions={<><Button size="lg">Start</Button><Button size="lg" variant="outline">Docs</Button></>} />
<FeatureGrid title="..." features={[...3 items]} />
<Section className="py-16"><Container size="sm">...social proof, FAQ, or CTA...</Container></Section>
```

Order: Navbar, Hero, FeatureGrid, Testimonials, Pricing, Faq, Cta, Footer. Skip sections you lack real content for rather than inventing it.

## Dashboard

```tsx
<AppShell brand="Acme" nav={[{ label: "Overview", href: "/", icon: <HomeIcon />, active: true }, ...]}>
 <div className="space-y-10">
  <PageHeader title="Overview" description="..." actions={<Button>New report</Button>} />
  <Section title="Key metrics">
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">{/* StatCard x4 */}</div>
  </Section>
  <Section title="Recent activity">
    <DataTable columns={cols} rows={rows} rowKey={(r) => r.id} empty={<EmptyState title="Nothing yet" />} />
  </Section>
 </div>
</AppShell>
```

## Settings page

```tsx
<Container size="md" className="space-y-10 py-8">
  <PageHeader title="Settings" />
  <Section title="Profile" description="How others see you.">
    <form className="max-w-sm space-y-4">
      <FormField label="Name" />
      <FormField label="Email" type="email" description="Used for sign-in." />
      <LoadingButton loading={pending} type="submit">
        Save
      </LoadingButton>
    </form>
  </Section>
</Container>
```

## Auth (sign in)

```tsx
<AuthCard
  mode="sign-in"
  loading={pending}
  errors={errors}
  onSubmit={signIn}
  footer={
    <>
      No account?{" "}
      <a href="/sign-up" className="underline">
        Sign up
      </a>
    </>
  }
/>
```

Render as the whole route. Same for sign-up with `mode="sign-up"`.

## Loading states

Mirror the loaded layout with `Skeleton` elements of the same size. Never show a spinner for a whole page.
