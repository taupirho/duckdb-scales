SELECT cs_warehouse_sk AS warehouse,
       count(*) AS sales_lines,
       sum(cs_quantity) AS units_sold,
       sum(cs_net_profit) AS net_profit
FROM scales_demo.catalog_sales
GROUP BY cs_warehouse_sk
ORDER BY net_profit DESC NULLS LAST, warehouse ASC NULLS LAST;
