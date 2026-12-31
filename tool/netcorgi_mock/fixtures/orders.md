# 合成订单接口

## GET /orders

### 200 application/json

```json-schema
{"type":"object","required":["items","total"],"properties":{"items":{"type":"array","items":{"type":"object","required":["id","amount"],"properties":{"id":{"type":"integer","minimum":1},"amount":{"type":"integer","minimum":0,"description":"金额，整数分"}}}},"total":{"type":"integer","minimum":0}}}
```

```json
{"items":[{"id":80001,"amount":12345}],"total":1}
```

## GET /orders/{id}

### 200 application/json

```json-schema
{"type":"object","required":["id","amount"],"properties":{"id":{"type":"integer","minimum":1},"amount":{"type":"integer","minimum":0,"description":"金额，整数分"}}}
```
