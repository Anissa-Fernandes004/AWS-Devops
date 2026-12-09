output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "public_subnet_ids" {
  description = "Public subnet IDs, one per AZ."
  value       = [for s in aws_subnet.public : s.id]
}

output "web_security_group_id" {
  description = "Security group for web instances."
  value       = aws_security_group.web.id
}
