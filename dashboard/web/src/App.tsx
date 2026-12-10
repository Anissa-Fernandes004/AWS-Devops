import { lazy, Suspense } from "react";
import { Shell } from "./components/Shell";
import { Skeleton } from "./components/ui";
import { useRoute } from "./lib/router";
import Overview from "./pages/Overview";
import Deployments from "./pages/Deployments";
import Environments from "./pages/Environments";
import Releases from "./pages/Releases";
import Observability from "./pages/Observability";

// Chart- and graph-heavy pages are split out of the main bundle.
const Infrastructure = lazy(() => import("./pages/Infrastructure"));
const Scaling = lazy(() => import("./pages/Scaling"));
const Cost = lazy(() => import("./pages/Cost"));

const PAGES = { overview: Overview, infrastructure: Infrastructure, deployments: Deployments, environments: Environments, scaling: Scaling, observability: Observability, releases: Releases, cost: Cost };

export default function App() {
  const { page } = useRoute();
  const Page = PAGES[page];
  return (
    <Shell>
      <Suspense fallback={<Skeleton rows={6} />}>
        <Page />
      </Suspense>
    </Shell>
  );
}
