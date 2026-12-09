# prod: the single always-on instance (~730 of the 750 free hours/month).
name_suffix             = "changeme"
cidr                    = "10.30.0.0/16"
ttl                     = "never"
max_size                = 3
deployment_config_name  = "CodeDeployDefault.OneAtATime"
enable_scaling_policies = true # 4 alarms
enable_rollback_alarms  = true # 2 alarms -> 6 of 10 free
