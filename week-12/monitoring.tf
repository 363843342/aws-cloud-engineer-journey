resource "aws_sns_topic" "alerts" {
  name = "training-alerts-w12"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_dashboard" "main" {
  dashboard_name = "training-dashboard-w12"
  dashboard_body = jsonencode({
    widgets = [{
      type   = "metric"
      width  = 12
      height = 6
      properties = {
        region = var.aws_region
        period = 60
        stat   = "Average"
        title  = "ECS CPU Utilization (Blue vs Green)"
        metrics = [
          ["AWS/ECS", "CPUUtilization", "ServiceName", aws_ecs_service.blue.name, "ClusterName", aws_ecs_cluster.training.name],
          ["AWS/ECS", "CPUUtilization", "ServiceName", aws_ecs_service.green.name, "ClusterName", aws_ecs_cluster.training.name]
        ]
      }
    }]
  })
}

resource "aws_cloudwatch_metric_alarm" "high_cpu" {
  alarm_name          = "high-cpu-property-api-w12"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 2
  threshold           = 70
  comparison_operator = "GreaterThanThreshold"
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    ClusterName = aws_ecs_cluster.training.name
    ServiceName = var.active_color == "blue" ? aws_ecs_service.blue.name : aws_ecs_service.green.name
  }
}

output "alb_dns" {
  value = aws_lb.main.dns_name
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "private_subnets" {
  value = module.vpc.private_subnets
}