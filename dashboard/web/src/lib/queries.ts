import { useQuery } from "@tanstack/react-query";
import { getData } from "./api";
import type { Cost, Deployments, Env, Releases, Scaling, Topology } from "./types";

export const useTopology = (env: Env) =>
  useQuery({ queryKey: ["topology", env], queryFn: () => getData<Topology>(`/api/topology?env=${env}`, `topology-${env}`) });

export const useDeployments = (env: Env) =>
  useQuery({
    queryKey: ["deployments", env],
    queryFn: () => getData<Deployments>(`/api/deployments?env=${env}`, `deployments-${env}`),
    refetchInterval: (q) => (q.state.data?.deployments.some((d) => d.status === "InProgress") ? 5000 : 30000),
  });

export const useReleases = () => useQuery({ queryKey: ["releases"], queryFn: () => getData<Releases>("/api/releases", "releases") });

export const useScaling = (env: Env) =>
  useQuery({ queryKey: ["scaling", env], queryFn: () => getData<Scaling>(`/api/scaling?env=${env}`, `scaling-${env}`), refetchInterval: 60000 });

export const useCost = () => useQuery({ queryKey: ["cost"], queryFn: () => getData<Cost>("/api/cost", "cost"), staleTime: 10 * 60 * 1000 });
